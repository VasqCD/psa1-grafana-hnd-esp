#!/usr/bin/env bash
# ---------------------------------------------------------------
# 06_firewall_selinux.sh : Paso 7. Abre el puerto de Grafana en firewalld y comprueba
# que SELinux sigue en Enforcing. Idempotente. NO desactiva ni firewalld ni SELinux.
#
# Notas de SELinux (ver el resultado real de la prueba en la VM al final del archivo):
#  - Los archivos aprovisionados en /etc/grafana/provisioning y /var/lib/grafana/dashboards
#    solo necesitan el contexto por defecto: lo corrige `restorecon -R` (lo hace el paso 5).
#  - Si algo se bloqueara, el diagnostico es: ausearch -m avc -ts recent | audit2why
#  - Un puerto no estandar se etiquetaria con: semanage port -a -t <tipo> -p tcp <puerto>
# ---------------------------------------------------------------
set -Eeuo pipefail
# shellcheck source=lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
activar_trap

check_root
check_rocky

# --- 1. firewalld instalado y activo ---
if ! paquete_instalado firewalld; then
    info "Instalando firewalld"
    dnf -y install firewalld
fi
if servicio_activo firewalld; then
    systemctl enable firewalld
else
    info "Iniciando firewalld"
    systemctl enable --now firewalld
fi

# --- 2. Abrir el puerto de Grafana (permanente y en la sesion actual) ---
PUERTO="${GRAFANA_PUERTO}/tcp"
if ! firewall-cmd --permanent --query-port="${PUERTO}" >/dev/null 2>&1; then
    firewall-cmd --permanent --add-port="${PUERTO}"
fi
# Si la regla permanente no esta cargada en ejecucion, se recarga (no corta conexiones)
if ! firewall-cmd --query-port="${PUERTO}" >/dev/null 2>&1; then
    firewall-cmd --reload
fi
firewall-cmd --query-port="${PUERTO}" >/dev/null \
    || error "El puerto ${PUERTO} no quedo abierto en firewalld"
ok "firewalld: ${PUERTO} abierto"

# --- 3. SELinux debe seguir en Enforcing (solo se comprueba, no se cambia) ---
MODO="$(getenforce)"
if [[ "${MODO}" == "Enforcing" ]]; then
    ok "SELinux en Enforcing"
else
    aviso "SELinux esta en ${MODO}; el laboratorio espera Enforcing (no se modifica desde aqui)"
fi

# --- 4. Contextos de lo aprovisionado y denegaciones recientes de grafana ---
restorecon -R "${GRAFANA_DIR_PROV}" >/dev/null 2>&1 || true
if command -v ausearch >/dev/null 2>&1 \
   && ausearch -m avc -ts recent -c grafana 2>/dev/null | grep -q 'avc:'; then
    aviso "Hay denegaciones SELinux recientes de grafana: revisa 'ausearch -m avc -ts recent'"
fi
