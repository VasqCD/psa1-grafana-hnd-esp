#!/usr/bin/env bash
# ---------------------------------------------------------------
# install.sh : punto de entrada unico. Solo orquesta, no instala nada
# por si mismo: carga config.env y lib.sh y llama los pasos en orden.
#
# Uso:
#   sudo ./install.sh                 instalacion completa
#   sudo ./install.sh --sin-descarga  usa data/respaldo/ (los pasos 2 y 3 lo respetan)
#   sudo ./install.sh --paso N        corre solo el paso N (0 a 7)
#   sudo ./install.sh --con-mqtt      ademas instala Mosquitto + Node-RED (opcional)
# ---------------------------------------------------------------
set -Eeuo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=scripts/lib.sh
source "${DIR}/scripts/lib.sh"
activar_trap

# --- Lectura de flags ---
SIN_DESCARGA=0
CON_MQTT=0
SOLO_PASO=""
while [[ $# -gt 0 ]]; do
    case "$1" in
        --sin-descarga) SIN_DESCARGA=1 ;;
        --con-mqtt)     CON_MQTT=1 ;;
        --paso)
            [[ "${2:-}" =~ ^[0-7]$ ]] || error "--paso necesita un numero de 0 a 7"
            SOLO_PASO="$2"; shift ;;
        -h|--help)
            sed -n '2,12p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'
            exit 0 ;;
        *) error "Opcion desconocida: $1 (usa --help)" ;;
    esac
    shift
done
export SIN_DESCARGA CON_MQTT

# --- Pasos, en orden. Formato: "numero:script:descripcion" ---
PASOS=(
    "0:00_prerequisitos.sh:Verificando prerequisitos"
    "1:01_mysql.sh:Instalando y configurando MySQL"
    "2:02_descargar_datos.sh:Descargando bases de datos oficiales"
    "3:03_etl.sh:Ejecutando el ETL (unificando datos)"
    "4:04_cargar_mysql.sh:Creando esquema y cargando MySQL"
    "5:05_grafana.sh:Instalando y aprovisionando Grafana"
    "6:06_firewall_selinux.sh:Configurando firewall y SELinux"
    "7:07_verificar.sh:Verificando la instalacion"
)

# --- Preparacion del log (todo el detalle de comandos va aqui) ---
check_root
check_rocky
mkdir -p "$(dirname "${LOG_INSTALL}")"
touch "${LOG_INSTALL}"
chmod 640 "${LOG_INSTALL}"
exec 3>&1                      # fd 3 = pantalla; los scripts escriben mensajes cortos ahi
export LOG_INSTALL

msg "${C_NEGRITA}PSA1 - Grafana Honduras vs Espana (Rocky ${ROCKY_MAYOR})${C_FIN}"
msg "Log completo: ${LOG_INSTALL}"

# Corre un paso: el detalle va al log, el resumen a la pantalla
ejecutar_paso() {
    local num="$1" script="$2" desc="$3"
    paso "$((num + 1))" "${desc}"
    # Con --sin-descarga no se baja nada: el paso 2 se omite (el 3 copia el respaldo)
    if [[ "${SIN_DESCARGA}" -eq 1 && "${num}" -eq 2 ]]; then
        paso_omitido "--sin-descarga"
        return 0
    fi
    bash "${DIR}/scripts/${script}" >>"${LOG_INSTALL}" 2>&1 || {
        local codigo=$?
        printf '\n%s[ERROR]%s fallo el paso %s (%s), codigo %s\n' \
            "${C_ROJO}" "${C_FIN}" "${num}" "${script}" "${codigo}" >&3
        printf 'Ultimas lineas del log:\n' >&3
        tail -n 15 "${LOG_INSTALL}" >&3
        exit "${codigo}"
    }
    paso_ok
}

for entrada in "${PASOS[@]}"; do
    IFS=: read -r num script desc <<<"${entrada}"
    if [[ -n "${SOLO_PASO}" && "${SOLO_PASO}" != "${num}" ]]; then
        continue
    fi
    ejecutar_paso "${num}" "${script}" "${desc}"
done

# --- Paso opcional: MQTT + Node-RED ---
if [[ "${CON_MQTT}" -eq 1 && -z "${SOLO_PASO}" ]]; then
    if [[ -x "${DIR}/scripts/08_nodered_mqtt.sh" ]]; then
        msg "Paso opcional: Node-RED + MQTT"
        bash "${DIR}/scripts/08_nodered_mqtt.sh" >>"${LOG_INSTALL}" 2>&1
    else
        aviso "--con-mqtt: scripts/08_nodered_mqtt.sh todavia no existe (fase 9 opcional)"
    fi
fi

# --- Resumen final: lo que necesita quien instala para entrar ---
if [[ -z "${SOLO_PASO}" || "${SOLO_PASO}" == "7" ]]; then
    IP_VM="$(hostname -I 2>/dev/null | awk '{print $1}')"
    CLAVE_GRAFANA="$(cred_get "${CRED_GRAFANA_ADMIN}")"
    msg ""
    msg "${C_VERDE}${C_NEGRITA}Instalacion terminada: MySQL y Grafana desplegados.${C_FIN}"
    if [[ "${GRAFANA_ACCESO_ANONIMO}" == "si" ]]; then
        msg "  Ver el dashboard (sin clave, solo lectura):"
        msg "      http://${IP_VM:-localhost}:${GRAFANA_PUERTO}/d/${GRAFANA_DASHBOARD_UID}"
    fi
    msg "  Panel de administracion de Grafana (con clave):"
    msg "      http://${IP_VM:-localhost}:${GRAFANA_PUERTO}/login"
    msg "  Usuario   : ${GRAFANA_USUARIO_ADMIN}"
    # La clave va solo a la pantalla (fd 3), nunca al log: msg() copiaria el secreto en LOG_INSTALL
    printf '  Clave     : %s\n' "${CLAVE_GRAFANA:-(ver ${ARCHIVO_CREDENCIALES})}" >&3
    msg "  Credenciales de MySQL y Grafana: ${ARCHIVO_CREDENCIALES} (solo root)"
    msg "  Log completo: ${LOG_INSTALL}"
fi
