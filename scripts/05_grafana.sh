#!/usr/bin/env bash
# ---------------------------------------------------------------
# 05_grafana.sh : Paso 6. Instala Grafana desde el repo oficial RPM, genera la clave
# de admin, aprovisiona el datasource MySQL y el proveedor de dashboards, y verifica
# todo por la API. Idempotente: se puede correr N veces; solo recarga lo que cambio y
# no reinicia Grafana si ya esta en marcha. La clave de admin queda en ARCHIVO_CREDENCIALES.
# ---------------------------------------------------------------
set -Eeuo pipefail
# shellcheck source=lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
activar_trap

check_root
check_rocky

TMP_DIR="$(mktemp -d)"
trap 'rm -rf "${TMP_DIR}"' EXIT

URL_BASE="http://localhost:${GRAFANA_PUERTO}"

# curl_admin RUTA [opciones curl]: llama a la API como admin. Las credenciales viajan
# por stdin (-K -), nunca como argumento, para que no aparezcan en `ps` ni en el log.
curl_admin() {
    local ruta="$1"; shift
    printf 'user = "%s:%s"\n' "${GRAFANA_USUARIO_ADMIN}" "$(cred_get "${CRED_GRAFANA_ADMIN}")" \
        | curl -sS --max-time 20 -K - "$@" "${URL_BASE}${ruta}"
}

# instala_si_cambia ORIGEN DESTINO MODO: copia con dueño grafana:grafana solo si el
# contenido cambio. Devuelve 0 si copio y 1 si ya estaba igual.
instala_si_cambia() {
    if [[ -f "$2" ]] && cmp -s "$1" "$2"; then
        return 1
    fi
    install -m "$3" -o "${GRAFANA_USUARIO_SISTEMA}" -g "${GRAFANA_USUARIO_SISTEMA}" "$1" "$2"
    return 0
}

# --- 1. Repositorio oficial RPM (llave GPG + archivo .repo) ---
# Contenido tomado de la documentacion oficial de Grafana (RHEL/Fedora).
REPO_NUEVO="${TMP_DIR}/grafana.repo"
cat >"${REPO_NUEVO}" <<EOF
[grafana]
name=grafana
baseurl=${GRAFANA_REPO_URL}
repo_gpgcheck=1
enabled=1
gpgcheck=1
gpgkey=${GRAFANA_GPG_URL}
sslverify=1
EOF
if [[ ! -f "${GRAFANA_REPO_ARCHIVO}" ]] || ! cmp -s "${REPO_NUEVO}" "${GRAFANA_REPO_ARCHIVO}"; then
    info "Configurando el repositorio de Grafana (${GRAFANA_REPO_URL})"
    curl -fsSL --retry "${CURL_REINTENTOS}" --retry-delay "${CURL_ESPERA}" \
        -o "${TMP_DIR}/gpg.key" "${GRAFANA_GPG_URL}" \
        || error "No se pudo descargar la llave GPG de ${GRAFANA_GPG_URL}"
    rpm --import "${TMP_DIR}/gpg.key"
    install -m 644 "${REPO_NUEVO}" "${GRAFANA_REPO_ARCHIVO}"
    restorecon "${GRAFANA_REPO_ARCHIVO}" 2>/dev/null || true
fi

# --- 2. Instalar Grafana (si no esta ya) ---
if paquete_instalado "${GRAFANA_PAQUETE}"; then
    info "Grafana ya instalado ($(rpm -q "${GRAFANA_PAQUETE}")), no se reinstala"
else
    info "Instalando ${GRAFANA_PAQUETE} (puede tardar)"
    dnf -y install "${GRAFANA_PAQUETE}"
fi

# --- 3. Credenciales: clave de admin de Grafana y clave de MySQL de solo lectura ---
cred_generar "${CRED_GRAFANA_ADMIN}"
CLAVE_ADMIN="$(cred_get "${CRED_GRAFANA_ADMIN}")"
CLAVE_MYSQL_RO="$(cred_get "${CRED_MYSQL_GRAFANA}")"
[[ -n "${CLAVE_ADMIN}" ]] || error "No se pudo generar la clave de admin de Grafana"
[[ -n "${CLAVE_MYSQL_RO}" ]] || error "Falta ${CRED_MYSQL_GRAFANA} en ${ARCHIVO_CREDENCIALES}: corre antes el paso de MySQL"

# --- 4. Aprovisionamiento: datasource y proveedor de dashboards ---
# Las plantillas del repo llevan marcadores @@NOMBRE@@. Se rellenan con sed usando los
# valores de config.env (la clave sale del archivo de credenciales, nunca del repo).
# Los valores son hex o texto simple, asi que no necesitan escape para sed.
DIR_DS="${GRAFANA_DIR_PROV}/datasources"
DIR_DB="${GRAFANA_DIR_PROV}/dashboards"
DIR_DB_PADRE="$(dirname "${GRAFANA_DIR_DASHBOARDS}")"
mkdir -p "${DIR_DS}" "${DIR_DB}" "${GRAFANA_DIR_DASHBOARDS}"

sed -e "s|@@GRAFANA_DATASOURCE_UID@@|${GRAFANA_DATASOURCE_UID}|g" \
    -e "s|@@MYSQL_PUERTO@@|${MYSQL_PUERTO}|g" \
    -e "s|@@MYSQL_BD@@|${MYSQL_BD}|g" \
    -e "s|@@MYSQL_USUARIO_GRAFANA@@|${MYSQL_USUARIO_GRAFANA}|g" \
    -e "s|@@MYSQL_PASSWORD_GRAFANA@@|${CLAVE_MYSQL_RO}|g" \
    "${REPO_DIR}/grafana/provisioning/datasources/mysql.yaml" >"${TMP_DIR}/mysql.yaml"
sed -e "s|@@GRAFANA_DIR_DASHBOARDS@@|${GRAFANA_DIR_DASHBOARDS}|g" \
    "${REPO_DIR}/grafana/provisioning/dashboards/psa1.yaml" >"${TMP_DIR}/psa1.yaml"
if grep -q '@@' "${TMP_DIR}/mysql.yaml" "${TMP_DIR}/psa1.yaml"; then
    error "Quedaron marcadores @@...@@ sin reemplazar en las plantillas de aprovisionamiento"
fi

# El datasource lleva la clave: modo 640 (solo root y grafana leen).
CAMBIO_DS=0
if instala_si_cambia "${TMP_DIR}/mysql.yaml" "${DIR_DS}/psa1-mysql.yaml" 640; then CAMBIO_DS=1; fi
# Si el proveedor de dashboards (psa1.yaml) es nuevo o cambio, Grafana en marcha debe
# recargarlo por API (paso 8); si no, no veria la nueva ruta hasta reiniciar.
CAMBIO_PROV=0
if instala_si_cambia "${TMP_DIR}/psa1.yaml" "${DIR_DB}/psa1.yaml" 644; then CAMBIO_PROV=1; fi

# Dashboard: se regenera desde MySQL en cada instalacion (un panel por cada fila de la
# tabla indicador). El generador solo usa la libreria estandar: sirve el python del venv
# o el del sistema. Todo se escribe en un directorio temporal, nunca en el repo.
# La clave de grafana_ro va en un .cnf temporal modo 600 (no en la linea de comandos).
DASH_NOMBRE="${GRAFANA_DASHBOARD_ARCHIVO}"
DASH_VERSIONADO="${REPO_DIR}/${GRAFANA_DIR_PROV_DASHBOARDS_REPO}/${DASH_NOMBRE}"
DASH_GENERADO="${TMP_DIR}/gen/${DASH_NOMBRE}"
CNF_GEN="${TMP_DIR}/generador.cnf"
mkdir -p "${TMP_DIR}/gen"
( umask 077
  printf '[client]\nuser=%s\npassword=%s\nhost=%s\nport=%s\n' "${MYSQL_USUARIO_GRAFANA}" \
      "${CLAVE_MYSQL_RO}" "${MYSQL_HOST}" "${MYSQL_PUERTO}" >"${CNF_GEN}" )
chmod 600 "${CNF_GEN}"
PY_GEN="${DIR_VENV}/bin/python3"
[[ -x "${PY_GEN}" ]] || PY_GEN="$(command -v python3 || true)"
ORIGEN_DASH=""
if [[ -n "${PY_GEN}" ]] && "${PY_GEN}" "${REPO_DIR}/etl/generar_dashboard.py" --estricto \
        --mysql-cnf "${CNF_GEN}" --bd "${MYSQL_BD}" --datasource-uid "${GRAFANA_DATASOURCE_UID}" \
        --uid "${GRAFANA_DASHBOARD_UID}" --salida "${DASH_GENERADO}" >>"${LOG_INSTALL}" 2>&1; then
    ORIGEN_DASH="${DASH_GENERADO}"
    info "Dashboard regenerado desde MySQL"
elif [[ -f "${DASH_VERSIONADO}" ]]; then
    aviso "No se pudo regenerar el dashboard desde MySQL: se usa el JSON versionado del repo"
    ORIGEN_DASH="${DASH_VERSIONADO}"
else
    error "No se pudo generar el dashboard y no existe ${GRAFANA_DIR_PROV_DASHBOARDS_REPO}/${DASH_NOMBRE} en el repo"
fi

# Se instala solo si cambio; Grafana lo relee solo (updateIntervalSeconds).
if instala_si_cambia "${ORIGEN_DASH}" "${GRAFANA_DIR_DASHBOARDS}/${DASH_NOMBRE}" 644; then
    info "Dashboard instalado: ${DASH_NOMBRE}"
fi
# Directorios de dashboards a nombre de grafana (mkdir -p los creo como root)
chown "${GRAFANA_USUARIO_SISTEMA}:${GRAFANA_USUARIO_SISTEMA}" "${GRAFANA_DIR_DASHBOARDS}" "${DIR_DB_PADRE}"

# Contexto SELinux correcto en todo lo aprovisionado
restorecon -Rv "${DIR_DS}" "${DIR_DB}" "${DIR_DB_PADRE}" >/dev/null 2>&1 || true

# --- 4b. Acceso anonimo de solo lectura (opcional, GRAFANA_ACCESO_ANONIMO en config.env) ---
# Se activa con variables de entorno GF_* en el EnvironmentFile del servicio (no se edita
# grafana.ini). Un bloque marcado permite quitarlo o cambiarlo sin tocar el resto.
MARCA_INI="# >>> psa1 acceso anonimo >>>"
MARCA_FIN="# <<< psa1 acceso anonimo <<<"
BLOQUE_ANON=""
# El rol anonimo solo puede ser Viewer (lectura): cualquier otro valor se rechaza
[[ "${GRAFANA_ROL_ANONIMO}" == "Viewer" ]] || error "GRAFANA_ROL_ANONIMO debe ser Viewer (solo lectura), no ${GRAFANA_ROL_ANONIMO}"
if [[ "${GRAFANA_ACCESO_ANONIMO}" == "si" ]]; then
    BLOQUE_ANON="${MARCA_INI}
GF_AUTH_ANONYMOUS_ENABLED=true
GF_AUTH_ANONYMOUS_ORG_ROLE=${GRAFANA_ROL_ANONIMO}
${MARCA_FIN}"
fi
# Archivo actual sin el bloque viejo + bloque nuevo (si aplica)
sed "/^${MARCA_INI}\$/,/^${MARCA_FIN}\$/d" "${GRAFANA_SYSCONFIG}" >"${TMP_DIR}/sysconfig"
[[ -z "${BLOQUE_ANON}" ]] || printf '%s\n' "${BLOQUE_ANON}" >>"${TMP_DIR}/sysconfig"
CAMBIO_ANON=0
if ! cmp -s "${TMP_DIR}/sysconfig" "${GRAFANA_SYSCONFIG}"; then
    install -m 644 -o root -g root "${TMP_DIR}/sysconfig" "${GRAFANA_SYSCONFIG}"
    restorecon "${GRAFANA_SYSCONFIG}" 2>/dev/null || true
    CAMBIO_ANON=1
    info "Acceso anonimo de solo lectura: ${GRAFANA_ACCESO_ANONIMO}"
fi

# --- 5. Servicio ---
# Primera vez: enable --now (ya lee el aprovisionamiento al arrancar). Si ya corria y el
# datasource cambio, se recarga por API (paso 8) para no reiniciar innecesariamente.
if servicio_activo "${GRAFANA_SERVICIO}"; then
    systemctl enable "${GRAFANA_SERVICIO}"
    # Las variables GF_* solo se leen al arrancar: si cambio el acceso anonimo, reiniciar
    if [[ "${CAMBIO_ANON}" -eq 1 ]]; then
        info "Reiniciando ${GRAFANA_SERVICIO} para aplicar el acceso anonimo"
        systemctl restart "${GRAFANA_SERVICIO}"
    fi
else
    info "Iniciando ${GRAFANA_SERVICIO}"
    systemctl enable --now "${GRAFANA_SERVICIO}"
fi

# --- 6. Esperar a que Grafana este sano (/api/health) ---
SANO=0
for _ in $(seq 1 "${GRAFANA_ESPERA_SALUD}"); do
    # La salida va a una variable: con pipefail, `curl | grep -q` puede fallar por SIGPIPE
    SALUD="$(curl -fsS --max-time 3 "${URL_BASE}/api/health" 2>/dev/null || true)"
    if grep -Eq '"database": *"ok"' <<<"${SALUD}"; then
        SANO=1; break
    fi
    sleep 1
done
[[ "${SANO}" -eq 1 ]] || error "Grafana no respondio sano en ${GRAFANA_ESPERA_SALUD} s (journalctl -u ${GRAFANA_SERVICIO})"
info "Grafana responde en ${URL_BASE}"

# --- 7. Clave de admin: aplicarla solo si la guardada aun no funciona ---
# CLI oficial: `grafana cli admin reset-admin-password --password-from-stdin` (usuario
# id 1; comprobado con --help en Grafana 13). La clave entra por stdin, asi no aparece en
# `ps`. Se pasan --homepath y --config para que use la BD de /var/lib/grafana.
CODIGO="$(curl_admin /api/user -o /dev/null -w '%{http_code}' || true)"
if [[ "${CODIGO}" != "200" ]]; then
    info "Aplicando la clave de admin con el CLI de Grafana"
    printf '%s\n' "${CLAVE_ADMIN}" \
        | grafana cli --homepath /usr/share/grafana --config /etc/grafana/grafana.ini \
            admin reset-admin-password --password-from-stdin >/dev/null
    CODIGO="$(curl_admin /api/user -o /dev/null -w '%{http_code}' || true)"
fi
[[ "${CODIGO}" == "200" ]] || error "La API rechazo a ${GRAFANA_USUARIO_ADMIN} con la clave guardada (HTTP ${CODIGO})"
ok "Clave de admin aplicada y verificada por la API"

# --- 8. Recargar datasource y proveedor si sus archivos cambiaron con Grafana en marcha ---
if [[ "${CAMBIO_DS}" -eq 1 ]]; then
    curl_admin /api/admin/provisioning/datasources/reload -X POST -o /dev/null || true
fi
if [[ "${CAMBIO_PROV}" -eq 1 ]]; then
    info "Recargando el proveedor de dashboards"
    curl_admin /api/admin/provisioning/dashboards/reload -X POST -o /dev/null || true
fi

# --- 9. Verificar que el datasource existe y conecta a MySQL ---
UID_DS="${GRAFANA_DATASOURCE_UID}"
SALUD_DS=""
for _ in $(seq 1 15); do
    SALUD_DS="$(curl_admin "/api/datasources/uid/${UID_DS}/health" || true)"
    if grep -Eq '"status": *"OK"' <<<"${SALUD_DS}"; then break; fi
    sleep 2
done
grep -Eq '"status": *"OK"' <<<"${SALUD_DS}" \
    || error "El datasource ${UID_DS} no conecta a MySQL: ${SALUD_DS}"
LISTA_DS="$(curl_admin /api/datasources || true)"
grep -Eq "\"uid\": *\"${UID_DS}\"" <<<"${LISTA_DS}" \
    || error "El datasource ${UID_DS} no aparece en /api/datasources"
ok "Datasource ${UID_DS} conecta a MySQL"

# Dashboard: esperar (hasta GRAFANA_ESPERA_DASHBOARD s) a que la API lo sirva; si no, error
CODIGO_DB=""
for _ in $(seq 1 "${GRAFANA_ESPERA_DASHBOARD}"); do
    CODIGO_DB="$(curl_admin "/api/dashboards/uid/${GRAFANA_DASHBOARD_UID}" -o /dev/null -w '%{http_code}' || true)"
    [[ "${CODIGO_DB}" == "200" ]] && break
    sleep 1
done
[[ "${CODIGO_DB}" == "200" ]] \
    || error "El dashboard ${GRAFANA_DASHBOARD_UID} no aparece tras ${GRAFANA_ESPERA_DASHBOARD} s (HTTP ${CODIGO_DB}); revisa el JSON y journalctl -u ${GRAFANA_SERVICIO}"
ok "Dashboard ${GRAFANA_DASHBOARD_UID} aprovisionado"

# --- 10. Resumen (sin imprimir la clave) ---
IP_VM="$(hostname -I | awk '{print $1}')"
ok "Grafana: http://${IP_VM:-localhost}:${GRAFANA_PUERTO}  usuario: ${GRAFANA_USUARIO_ADMIN}  clave: ${CRED_GRAFANA_ADMIN} en ${ARCHIVO_CREDENCIALES}"
