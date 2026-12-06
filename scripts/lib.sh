#!/usr/bin/env bash
# ---------------------------------------------------------------
# lib.sh : funciones comunes para todos los pasos de la instalacion.
# Cada script hace `source "$(dirname "$0")/lib.sh"` al inicio.
# ---------------------------------------------------------------

# Raiz del repositorio (un nivel arriba de scripts/)
REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
export REPO_DIR

# Variables de configuracion
# shellcheck source=../config.env
source "${REPO_DIR}/config.env"

# --- Descriptor 3 = pantalla. Los mensajes cortos van a la pantalla (fd 3)
# --- y el detalle de los comandos va al log. Si el script corre solo
# --- (sin install.sh) el fd 3 se apunta a la salida normal.
{ true >&3; } 2>/dev/null || exec 3>&1

# --- Colores (solo si la pantalla es una terminal) ---
if [[ -t 3 ]] || [[ -t 1 ]]; then
    C_VERDE=$'\e[32m'; C_ROJO=$'\e[31m'; C_AMARILLO=$'\e[33m'
    C_AZUL=$'\e[34m'; C_NEGRITA=$'\e[1m'; C_FIN=$'\e[0m'
else
    C_VERDE=""; C_ROJO=""; C_AMARILLO=""; C_AZUL=""; C_NEGRITA=""; C_FIN=""
fi

# Escribe una linea en el log con fecha (no toca la pantalla)
log() {
    printf '%s %s\n' "$(date '+%F %T')" "$*" >>"${LOG_INSTALL}" 2>/dev/null || true
}

# Mensaje corto en pantalla (y copia en el log)
msg()  { printf '%s\n' "$*" >&3; log "$*"; }
info() { msg "${C_AZUL}[i]${C_FIN} $*"; }
aviso(){ msg "${C_AMARILLO}[!]${C_FIN} $*"; }
ok()   { msg "${C_VERDE}[OK]${C_FIN} $*"; }

# Termina con un mensaje de error claro
error() {
    msg "${C_ROJO}[ERROR]${C_FIN} $*"
    exit 1
}

# Encabezado de paso: paso 3 "Ejecutando el ETL"  ->  [3/8] Ejecutando el ETL...
TOTAL_PASOS=8
paso() {
    local n="$1"; shift
    printf '%s[%s/%s]%s %s... ' "${C_NEGRITA}" "${n}" "${TOTAL_PASOS}" "${C_FIN}" "$*" >&3
    log "=== PASO ${n}: $* ==="
}
paso_ok()  { printf '%sOK%s\n' "${C_VERDE}" "${C_FIN}" >&3; }
paso_omitido() { printf '%sOMITIDO%s (%s)\n' "${C_AMARILLO}" "${C_FIN}" "$*" >&3; }

# --- Trap de errores: dice en que archivo y linea fallo ---
_al_fallar() {
    local codigo=$? linea="$1" comando="$2"
    printf '\n%s[ERROR]%s fallo en %s linea %s (codigo %s): %s\n' \
        "${C_ROJO}" "${C_FIN}" "${BASH_SOURCE[1]:-?}" "${linea}" "${codigo}" "${comando}" >&3
    printf 'Revisa el detalle en %s\n' "${LOG_INSTALL}" >&3
    log "FALLO linea ${linea} codigo ${codigo}: ${comando}"
    exit "${codigo}"
}
activar_trap() { trap '_al_fallar "${LINENO}" "${BASH_COMMAND}"' ERR; }

# --- Verificaciones de entorno ---
check_root() {
    [[ ${EUID} -eq 0 ]] || error "Este script debe correr como root. Usa: sudo ./install.sh"
}

check_rocky() {
    [[ -r /etc/os-release ]] || error "No se encontro /etc/os-release"
    # shellcheck disable=SC1091
    local id version
    id="$(. /etc/os-release && echo "${ID}")"
    version="$(. /etc/os-release && echo "${VERSION_ID}")"
    [[ "${id}" == "rocky" ]] || error "Se requiere Rocky Linux (se detecto: ${id})"
    ROCKY_MAYOR="${version%%.*}"
    export ROCKY_MAYOR
}

# --- Credenciales: archivo clave=valor, permisos 600, solo root ---
cred_init() {
    if [[ ! -f "${ARCHIVO_CREDENCIALES}" ]]; then
        install -m 600 /dev/null "${ARCHIVO_CREDENCIALES}"
    fi
    chmod 600 "${ARCHIVO_CREDENCIALES}"
}

# cred_get CLAVE -> imprime el valor (vacio si no existe)
cred_get() {
    [[ -f "${ARCHIVO_CREDENCIALES}" ]] || return 0
    grep -E "^$1=" "${ARCHIVO_CREDENCIALES}" | head -n1 | cut -d= -f2- || true
}

# cred_set CLAVE VALOR -> reemplaza o agrega
cred_set() {
    cred_init
    if grep -qE "^$1=" "${ARCHIVO_CREDENCIALES}"; then
        sed -i "s|^$1=.*|$1=$2|" "${ARCHIVO_CREDENCIALES}"
    else
        printf '%s=%s\n' "$1" "$2" >>"${ARCHIVO_CREDENCIALES}"
    fi
}

# cred_generar CLAVE -> si no existe, crea una clave aleatoria (idempotente)
cred_generar() {
    if [[ -z "$(cred_get "$1")" ]]; then
        # hex: sin caracteres especiales que rompan SQL, sed o YAML
        cred_set "$1" "$(openssl rand -hex 16)"
    fi
}

# --- Utilidades ---
paquete_instalado() { rpm -q "$1" >/dev/null 2>&1; }
servicio_activo()   { systemctl is-active --quiet "$1"; }
