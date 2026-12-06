#!/usr/bin/env bash
# ---------------------------------------------------------------
# uninstall.sh : revierte la instalacion para probar desde cero.
# DESTRUCTIVO: borra la BD, los datos descargados y (opcional) los paquetes.
# Pide confirmacion antes de borrar. Con --si no pregunta.
# Uso: sudo ./uninstall.sh [--si] [--paquetes]
#   --paquetes  tambien desinstala MySQL (mysql8.4*) y grafana
# ---------------------------------------------------------------
set -Eeuo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=scripts/lib.sh
source "${DIR}/scripts/lib.sh"
activar_trap
check_root

CONFIRMADO=0
QUITAR_PAQUETES=0
for a in "$@"; do
    case "$a" in
        --si) CONFIRMADO=1 ;;
        --paquetes) QUITAR_PAQUETES=1 ;;
        *) error "Opcion desconocida: $a" ;;
    esac
done

if [[ "${CONFIRMADO}" -ne 1 ]]; then
    echo "Esto borrara: BD '${MYSQL_BD}', usuarios MySQL del proyecto, ${PSA1_HOME},"
    echo "el dashboard y el datasource de Grafana, y ${ARCHIVO_CREDENCIALES}."
    [[ "${QUITAR_PAQUETES}" -eq 1 ]] && echo "TAMBIEN desinstalara MySQL (y borrara /var/lib/mysql) y Grafana."
    read -r -p "Escribe SI para continuar: " r
    [[ "${r}" == "SI" ]] || error "Cancelado."
fi

# --- 1. MySQL: borrar BD y usuarios del proyecto (si el servicio esta activo) ---
if servicio_activo "${MYSQL_SERVICIO}"; then
    mysql -e "DROP DATABASE IF EXISTS \`${MYSQL_BD}\`;
              DROP USER IF EXISTS '${MYSQL_USUARIO_ETL}'@'localhost';
              DROP USER IF EXISTS '${MYSQL_USUARIO_GRAFANA}'@'localhost';" \
        || aviso "No se pudo limpiar MySQL (revisa acceso de root)"
fi
rm -f "${MYSQL_CNF_PSA1}"

# --- 2. Grafana: quitar aprovisionamiento y dashboards del proyecto ---
rm -f "${GRAFANA_DIR_PROV}/datasources/mysql.yaml" "${GRAFANA_DIR_PROV}/dashboards/psa1.yaml"
rm -rf "${GRAFANA_DIR_DASHBOARDS}"
if servicio_activo "${GRAFANA_SERVICIO}"; then systemctl restart "${GRAFANA_SERVICIO}"; fi

# Acceso anonimo: quitar el bloque marcado de /etc/sysconfig/grafana-server
if [[ -f "${GRAFANA_SYSCONFIG}" ]]; then
    sed -i "/^# >>> psa1 acceso anonimo >>>\$/,/^# <<< psa1 acceso anonimo <<<\$/d" "${GRAFANA_SYSCONFIG}"
fi

# --- 3. Firewall ---
if command -v firewall-cmd >/dev/null && firewall-cmd --state >/dev/null 2>&1; then
    firewall-cmd --permanent --remove-port="${GRAFANA_PUERTO}/tcp" >/dev/null 2>&1 || true
    firewall-cmd --reload >/dev/null 2>&1 || true
fi

# --- 4. Archivos del proyecto ---
rm -rf "${PSA1_HOME}"
rm -f "${ARCHIVO_CREDENCIALES}"

# --- 5. Paquetes (solo si se pidio) ---
if [[ "${QUITAR_PAQUETES}" -eq 1 ]]; then
    systemctl disable --now "${GRAFANA_SERVICIO}" "${MYSQL_SERVICIO}" 2>/dev/null || true
    dnf -y remove grafana 'mysql8.4*' mysql-server mysql || true
    rm -rf /var/lib/mysql /var/log/mysql /root/.my.cnf
    rm -f /etc/yum.repos.d/grafana.repo
fi

ok "Desinstalacion terminada. Ya puedes correr: sudo ./install.sh"
