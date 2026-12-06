#!/usr/bin/env bash
# ---------------------------------------------------------------
# 03_etl.sh : deja listos los 4 CSV limpios en DIR_SALIDA.
#
# Camino normal : venv + pandas + etl/unificar_datos.py sobre las descargas.
# Camino RESPALDO: copia data/respaldo/*.csv (CSV LIMPIOS ya generados, no
#                  los crudos). Se usa si:
#                    - SIN_DESCARGA=1 (flag --sin-descarga), o
#                    - existe la marca ${DIR_DESCARGAS}/.usar_respaldo (la deja
#                      el paso 2 cuando una descarga falla), o
#                    - el ETL o su validacion fallan con datos frescos.
# Idempotente: el venv se reutiliza y los CSV se regeneran/sobrescriben.
# ---------------------------------------------------------------
set -Eeuo pipefail
# shellcheck source=lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
activar_trap

check_root

MARCA="${DIR_DESCARGAS}/.usar_respaldo"
RESPALDO="${REPO_DIR}/data/respaldo"
ETL="${REPO_DIR}/etl/unificar_datos.py"
ARCHIVOS_SALIDA=(grafana_hnd_esp_largo.csv grafana_hnd_esp_ancho.csv
                 poblacion_departamentos_hnd.csv catalogo_indicadores.csv)

mkdir -p "${DIR_SALIDA}"

# --- 1. Validacion de una carpeta con los CSV limpios ---
# valida_salida CARPETA : cuenta filas del largo, indicadores distintos y
# departamentos. Usa el python3 del sistema (modulo csv, sin pandas) para
# poder validar tambien el respaldo sin venv. Devuelve 0 si todo cuadra.
valida_salida() {
    local dir="$1" f
    for f in "${ARCHIVOS_SALIDA[@]}"; do
        [[ -s "${dir}/${f}" ]] || { echo "falta o esta vacio: ${dir}/${f}"; return 1; }
    done
    python3 - "${dir}" "${ESPERADO_VALORES_MIN}" "${ESPERADO_INDICADORES}" \
                       "${ESPERADO_DEPARTAMENTOS}" <<'PY'
import csv, sys
d, min_filas, n_ind, n_dep = sys.argv[1], int(sys.argv[2]), int(sys.argv[3]), int(sys.argv[4])
with open(f"{d}/grafana_hnd_esp_largo.csv", newline="", encoding="utf-8") as fh:
    filas = list(csv.DictReader(fh))
with open(f"{d}/poblacion_departamentos_hnd.csv", newline="", encoding="utf-8") as fh:
    deptos = list(csv.DictReader(fh))
indicadores = {r["indicador"] for r in filas}
print(f"VALIDACION: filas={len(filas)} indicadores={len(indicadores)} departamentos={len(deptos)}")
ok = len(filas) >= min_filas and len(indicadores) == n_ind and len(deptos) == n_dep
sys.exit(0 if ok else 1)
PY
}

# --- 2. Camino respaldo: copiar los CSV limpios del repo ---
# Se quita el retorno de carro (\r) por si el repo se bajo con finales de
# linea de Windows: asi LOAD DATA (paso 4) no arrastra "\r" en la ultima columna.
usar_respaldo() {
    local f
    for f in "${ARCHIVOS_SALIDA[@]}"; do
        [[ -s "${RESPALDO}/${f}" ]] || error "Falta el respaldo ${RESPALDO}/${f}"
        sed 's/\r$//' "${RESPALDO}/${f}" >"${DIR_SALIDA}/${f}.tmp"
        mv -f "${DIR_SALIDA}/${f}.tmp" "${DIR_SALIDA}/${f}"
    done
    valida_salida "${DIR_SALIDA}" || error "El respaldo de data/respaldo/ no pasa la validacion"
    ok "CSV limpios tomados de data/respaldo/ (RESPALDO) -> ${DIR_SALIDA}"
}

# --- 3. Camino normal: venv + pandas + ETL (en carpeta temporal) ---
# Devuelve 1 (sin abortar el script) si algo falla; el llamador cae al respaldo.
correr_etl() {
    local tmp
    # 3a. Entorno virtual en DIR_VENV: se reutiliza si ya funciona
    if [[ -x "${DIR_VENV}/bin/python" ]] && "${DIR_VENV}/bin/python" -m pip --version >/dev/null 2>&1; then
        echo "venv existente: ${DIR_VENV}"
    else
        echo "creando venv en ${DIR_VENV}"
        python3 -m venv --clear "${DIR_VENV}" || return 1
    fi
    # 3b. pandas dentro del venv (version fijada en config.env; no-op si ya esta)
    "${DIR_VENV}/bin/python" -m pip install --disable-pip-version-check "${PANDAS_ESPEC}" || return 1
    "${DIR_VENV}/bin/python" -c 'import pandas; print("pandas", pandas.__version__)' || return 1
    # 3c. ETL: escribe en una carpeta temporal y solo si valida se publica en DIR_SALIDA
    tmp="$(mktemp -d "${PSA1_HOME}/etl_tmp.XXXXXX")"
    if "${DIR_VENV}/bin/python" "${ETL}" --entrada "${DIR_DESCARGAS}" --salida "${tmp}" \
       && valida_salida "${tmp}"; then
        local f
        for f in "${ARCHIVOS_SALIDA[@]}"; do
            mv -f "${tmp}/${f}" "${DIR_SALIDA}/${f}"
        done
        rm -rf "${tmp}"
        return 0
    fi
    rm -rf "${tmp}"
    return 1
}

# --- 4. Decidir el camino ---
if [[ "${SIN_DESCARGA:-0}" -eq 1 || -f "${MARCA}" ]]; then
    info "Se usa el respaldo (--sin-descarga o descarga fallida en el paso 2)"
    usar_respaldo
elif correr_etl; then
    ok "ETL ejecutado con datos descargados -> ${DIR_SALIDA}"
else
    aviso "El ETL o su validacion fallaron con datos frescos: se usa el respaldo"
    usar_respaldo
fi

# --- 5. Resumen final (valida de nuevo lo que quedo en DIR_SALIDA) ---
msg "$(valida_salida "${DIR_SALIDA}")"
