#!/usr/bin/env bash
# ---------------------------------------------------------------
# 04_cargar_mysql.sh : Paso 5. Crea el esquema relacional y carga los CSV.
#   CSV -> staging (LOAD DATA LOCAL INFILE) -> tablas normalizadas -> vistas.
# Idempotente: el staging se vacia en cada corrida y 02_carga.sql usa
# INSERT ... ON DUPLICATE KEY UPDATE / NOT EXISTS, asi que recargar da los mismos conteos.
# Variable de entorno: SIN_DESCARGA=1 fuerza el uso de data/respaldo/.
# ---------------------------------------------------------------
set -Eeuo pipefail
# shellcheck source=lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
activar_trap

check_root

SIN_DESCARGA="${SIN_DESCARGA:-0}"
DIR_SQL="${REPO_DIR}/sql"
DIR_RESPALDO="${REPO_DIR}/data/respaldo"

# --- Carpeta temporal privada (se borra al salir) ---
TMP_DIR="$(mktemp -d)"
trap 'rm -rf "${TMP_DIR}"' EXIT

# --- 1. Credenciales del usuario de carga (las crea 01_mysql.sh) ---
CLAVE_ETL="$(cred_get "${CRED_MYSQL_ETL}")"
[[ -n "${CLAVE_ETL}" ]] || error "No hay clave de ${MYSQL_USUARIO_ETL} en ${ARCHIVO_CREDENCIALES}: corre antes el paso 1 (01_mysql.sh)"
servicio_activo "${MYSQL_SERVICIO}" || error "${MYSQL_SERVICIO} no esta activo: corre antes el paso 1 (01_mysql.sh)"

# La clave va en un archivo temporal 600, no en la linea de comandos
CNF_ETL="${TMP_DIR}/etl.cnf"
printf '[client]\nuser=%s\npassword=%s\n' "${MYSQL_USUARIO_ETL}" "${CLAVE_ETL}" >"${CNF_ETL}"
chmod 600 "${CNF_ETL}"

# Cliente mysql como psa1_etl, sobre la BD del proyecto, con utf8mb4 y LOCAL INFILE
mysql_etl() {
    mysql --defaults-extra-file="${CNF_ETL}" --default-character-set=utf8mb4 \
          --local-infile=1 "$@" "${MYSQL_BD}"
}

# --- 2. Elegir de donde salen los CSV ---
# Normal: DIR_SALIDA (los deja el ETL). Si falta alguno, o si SIN_DESCARGA=1,
# se copian los de data/respaldo/ a DIR_SALIDA.
mkdir -p "${DIR_SALIDA}"
preparar_csv() {
    local nombre="$1"
    local destino="${DIR_SALIDA}/${nombre}" respaldo="${DIR_RESPALDO}/${nombre}"
    if [[ "${SIN_DESCARGA}" == "1" ]]; then
        [[ -s "${respaldo}" ]] || error "Falta el respaldo ${respaldo}"
        cp -f "${respaldo}" "${destino}"
        info "${nombre}: copiado desde data/respaldo/ (SIN_DESCARGA=1)"
    elif [[ ! -s "${destino}" ]]; then
        [[ -s "${respaldo}" ]] || error "No existe ${destino} ni el respaldo ${respaldo}"
        cp -f "${respaldo}" "${destino}"
        aviso "${nombre}: no estaba en ${DIR_SALIDA}, se uso data/respaldo/"
    else
        info "${nombre}: se usa ${DIR_SALIDA}"
    fi
}
preparar_csv "${CSV_LARGO}"
preparar_csv "${CSV_DEPTOS}"
preparar_csv "${CSV_CATALOGO}"

# Encabezados esperados: si el ETL cambia las columnas hay que avisar, no cargar mal
verificar_encabezado() {
    local archivo="$1" esperado="$2" real
    real="$(head -n1 "${DIR_SALIDA}/${archivo}" | tr -d '\r')"
    [[ "${real}" == "${esperado}" ]] \
        || error "Encabezado inesperado en ${archivo}: '${real}' (se esperaba '${esperado}')"
}
verificar_encabezado "${CSV_LARGO}"    "fecha,anio,iso3,pais,categoria,indicador,unidad,valor,fuente,codigo"
verificar_encabezado "${CSV_DEPTOS}"   "fecha,codigo_departamento,departamento,poblacion,mujeres,hombres,pct_nacional"
verificar_encabezado "${CSV_CATALOGO}" "codigo,indicador,categoria,unidad,descripcion_original"

# Filas de datos de un CSV (sin el encabezado ni lineas vacias)
filas_csv() { awk 'NR>1 && NF' "${DIR_SALIDA}/$1" | wc -l | tr -d ' '; }

# --- 3. Esquema (tablas normalizadas y staging) ---
info "Creando esquema (01_schema.sql)"
mysql_etl <"${DIR_SQL}/01_schema.sql"

# --- 4. Staging: TRUNCATE + LOAD DATA LOCAL INFILE ---
# LOCAL descarta en silencio filas que no puede convertir (las baja a "warnings"),
# por eso despues de cada LOAD se ejecuta SHOW WARNINGS y se falla si hay alguno.
# ESCAPED BY '' = la barra invertida no es especial (los CSV de Python no la usan).
cargar_staging() {
    local tabla="$1" archivo="$2" terminador='\n' avisos
    # Si el CSV viniera con saltos Windows (CRLF) se ajusta el terminador de linea
    if grep -q $'\r' "${DIR_SALIDA}/${archivo}"; then terminador='\r\n'; fi
    avisos="$(mysql_etl -N -B <<EOF
TRUNCATE TABLE ${tabla};
LOAD DATA LOCAL INFILE '${DIR_SALIDA}/${archivo}'
INTO TABLE ${tabla}
CHARACTER SET utf8mb4
FIELDS TERMINATED BY ',' OPTIONALLY ENCLOSED BY '"' ESCAPED BY ''
LINES TERMINATED BY '${terminador}'
IGNORE 1 LINES;
SHOW WARNINGS;
EOF
    )"
    if [[ -n "${avisos}" ]]; then
        printf '%s\n' "${avisos}"
        error "LOAD DATA de ${archivo} genero advertencias (filas descartadas o recortadas)"
    fi
}
info "Cargando CSV al staging"
cargar_staging stg_largo         "${CSV_LARGO}"
cargar_staging stg_departamentos "${CSV_DEPTOS}"
cargar_staging stg_catalogo      "${CSV_CATALOGO}"

# Cuenta de control 1: filas del CSV == filas en staging (nada se pierde al cargar)
control_staging() {
    local tabla="$1" archivo="$2" en_csv en_stg
    en_csv="$(filas_csv "${archivo}")"
    en_stg="$(mysql_etl -N -B -e "SELECT COUNT(*) FROM ${tabla}")"
    printf '  %-20s CSV=%s staging=%s\n' "${tabla}" "${en_csv}" "${en_stg}"
    [[ "${en_csv}" == "${en_stg}" ]] \
        || error "${tabla}: el CSV tiene ${en_csv} filas y el staging ${en_stg}"
}
echo "Control CSV vs staging:"
control_staging stg_largo         "${CSV_LARGO}"
control_staging stg_departamentos "${CSV_DEPTOS}"
control_staging stg_catalogo      "${CSV_CATALOGO}"

# Control de formato: un CAST con texto no numerico no falla en el INSERT ... SELECT ...
# ON DUPLICATE KEY UPDATE (solo emite un warning y guardaria 0). Por eso se valida
# el staging con expresiones regulares ANTES de normalizar.
NUM='^-?[0-9]+([.][0-9]+)?([eE][+-]?[0-9]+)?$'
ENTERO='^[0-9]+$'
FECHA='^[0-9]{4}-[0-9]{2}-[0-9]{2}$'
MALAS_LARGO="$(mysql_etl -N -B -e "SELECT COUNT(*) FROM stg_largo WHERE
    (valor <> '' AND valor NOT REGEXP '${NUM}') OR anio NOT REGEXP '${ENTERO}'
    OR fecha NOT REGEXP '${FECHA}' OR iso3 = '' OR indicador = '' OR categoria = '' OR fuente = ''")"
MALAS_DEPTOS="$(mysql_etl -N -B -e "SELECT COUNT(*) FROM stg_departamentos WHERE
    poblacion NOT REGEXP '${ENTERO}' OR (mujeres <> '' AND mujeres NOT REGEXP '${ENTERO}')
    OR (hombres <> '' AND hombres NOT REGEXP '${ENTERO}')
    OR fecha NOT REGEXP '${FECHA}' OR codigo_departamento = ''")"
[[ "${MALAS_LARGO}" == "0" ]]  || error "stg_largo: ${MALAS_LARGO} filas con formato invalido (valor, anio, fecha o campos vacios)"
[[ "${MALAS_DEPTOS}" == "0" ]] || error "stg_departamentos: ${MALAS_DEPTOS} filas con formato invalido"

# --- 5. Staging -> tablas normalizadas -> seed -> vistas ---
info "Normalizando (02_carga.sql), sembrando indicadores (04_seed_indicadores.sql) y creando vistas (03_vistas.sql)"
mysql_etl <"${DIR_SQL}/02_carga.sql"
mysql_etl <"${DIR_SQL}/04_seed_indicadores.sql"
mysql_etl <"${DIR_SQL}/03_vistas.sql"

# --- 6. Control 2: staging vs tablas finales ---
# Consulta escalar como psa1_etl
escalar() { mysql_etl -N -B -e "$1"; }

STG_VALORES="$(escalar "SELECT COUNT(*) FROM stg_largo WHERE valor IS NOT NULL AND valor <> ''")"
STG_VACIOS="$(escalar "SELECT COUNT(*) FROM stg_largo WHERE valor IS NULL OR valor = ''")"
STG_INDIC="$(escalar "SELECT COUNT(DISTINCT indicador) FROM stg_largo")"
N_VALORES="$(escalar "SELECT COUNT(*) FROM valor_indicador")"
N_INDIC="$(escalar "SELECT COUNT(*) FROM indicador")"
N_PAISES="$(escalar "SELECT COUNT(DISTINCT pais_iso3) FROM valor_indicador")"
N_DEPTOS="$(escalar "SELECT COUNT(*) FROM departamento")"
N_POBL="$(escalar "SELECT COUNT(*) FROM poblacion_departamento")"
SIN_TITULO="$(escalar "SELECT COUNT(*) FROM indicador WHERE titulo = nombre")"
SIN_URL="$(escalar "SELECT COUNT(*) FROM fuente WHERE url IS NULL")"

echo "Control staging vs tablas finales:"
printf '  valores: staging con dato=%s (sin dato=%s) -> valor_indicador=%s\n' "${STG_VALORES}" "${STG_VACIOS}" "${N_VALORES}"
printf '  indicadores: staging=%s -> indicador=%s (titulo sin sembrar: %s)\n' "${STG_INDIC}" "${N_INDIC}" "${SIN_TITULO}"
printf '  departamentos=%s poblacion_departamento=%s paises=%s (fuentes sin url: %s)\n' \
    "${N_DEPTOS}" "${N_POBL}" "${N_PAISES}" "${SIN_URL}"

[[ "${N_VALORES}" == "${STG_VALORES}" ]] \
    || error "valor_indicador tiene ${N_VALORES} filas pero el staging aporta ${STG_VALORES} con dato: hay filas rechazadas"
[[ "${STG_VACIOS}" == "0" ]] || aviso "${STG_VACIOS} filas del CSV largo no traen valor y no se cargaron"
[[ "${N_INDIC}" == "${STG_INDIC}" ]] || error "indicador tiene ${N_INDIC} filas y el CSV trae ${STG_INDIC}"
[[ "${SIN_TITULO}" == "0" ]] || error "${SIN_TITULO} indicadores sin titulo en 04_seed_indicadores.sql"

# --- 7. Criterios de exito (valores esperados en config.env) ---
[[ "${N_INDIC}" == "${ESPERADO_INDICADORES}" ]]    || error "Indicadores: ${N_INDIC} (esperado ${ESPERADO_INDICADORES})"
[[ "${N_PAISES}" == "${ESPERADO_PAISES}" ]]        || error "Paises: ${N_PAISES} (esperado ${ESPERADO_PAISES})"
[[ "${N_DEPTOS}" == "${ESPERADO_DEPARTAMENTOS}" ]] || error "Departamentos: ${N_DEPTOS} (esperado ${ESPERADO_DEPARTAMENTOS})"
[[ "${N_POBL}" == "${ESPERADO_DEPARTAMENTOS}" ]]   || error "poblacion_departamento: ${N_POBL} (esperado ${ESPERADO_DEPARTAMENTOS})"
(( N_VALORES >= ESPERADO_VALORES_MIN ))            || error "valor_indicador: ${N_VALORES} (minimo ${ESPERADO_VALORES_MIN})"

# Resultado de ejemplo: IDH 2023 desde la vista (esperado HND 0.645 y ESP 0.918)
echo "v_series, idh 2023:"
mysql_etl -t -e "SELECT iso3, anio, indicador, titulo, ROUND(valor, 3) AS valor FROM v_series WHERE indicador='idh' AND anio=2023 ORDER BY iso3"

ok "MySQL cargado: ${N_VALORES} valores, ${N_INDIC} indicadores, ${N_PAISES} paises, ${N_DEPTOS} departamentos"
