#!/usr/bin/env bash
# ---------------------------------------------------------------
# 01_mysql.sh : Paso 2. Instala MySQL (no MariaDB), activa local_infile,
# crea la BD y los usuarios psa1_etl (ALL) y grafana_ro (solo SELECT).
# Idempotente: se puede correr N veces. Las contrasenas se generan una sola
# vez y se guardan en ARCHIVO_CREDENCIALES (permisos 600, fuera del repo).
# ---------------------------------------------------------------
set -Eeuo pipefail
# shellcheck source=lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
activar_trap

check_root
check_rocky

# --- Carpeta temporal privada (se borra al salir) ---
TMP_DIR="$(mktemp -d)"
trap 'rm -rf "${TMP_DIR}"' EXIT

# --- 1. Elegir el paquete de MySQL ---
# En Rocky 10 el paquete de AppStream se llama mysql8.4-server (no hay "mysql-server").
# Se prueban los nombres de MYSQL_PAQUETES_CANDIDATOS en orden; gana el primero
# que ya este instalado o que exista en los repositorios.
info "Buscando el paquete de MySQL en los repositorios (Rocky ${ROCKY_MAYOR})"
if paquete_instalado mariadb-server; then
    error "mariadb-server esta instalado y choca con MySQL. Quitalo a mano o usa otra VM."
fi
PAQUETE_SERVIDOR=""
for candidato in ${MYSQL_PAQUETES_CANDIDATOS}; do
    if paquete_instalado "${candidato}" \
       || [[ -n "$(dnf -q repoquery --available "${candidato}" 2>/dev/null | head -n1)" ]]; then
        PAQUETE_SERVIDOR="${candidato}"
        break
    fi
done
[[ -n "${PAQUETE_SERVIDOR}" ]] \
    || error "No se encontro ningun paquete de MySQL (${MYSQL_PAQUETES_CANDIDATOS}) en los repositorios"
# El cliente tiene el mismo nombre sin el sufijo -server (mysql8.4-server -> mysql8.4)
PAQUETE_CLIENTE="${PAQUETE_SERVIDOR%-server}"

# --- 2. Instalar servidor y cliente (si no estan ya) ---
if paquete_instalado "${PAQUETE_SERVIDOR}" && paquete_instalado "${PAQUETE_CLIENTE}"; then
    info "MySQL ya instalado (${PAQUETE_SERVIDOR}), no se reinstala"
else
    info "Instalando ${PAQUETE_SERVIDOR} y ${PAQUETE_CLIENTE} (puede tardar)"
    dnf -y install "${PAQUETE_SERVIDOR}" "${PAQUETE_CLIENTE}"
fi

# --- 3. Configuracion propia en /etc/my.cnf.d/psa1.cnf ---
# local_infile=1 en [mysqld]: el servidor acepta LOAD DATA LOCAL INFILE.
# local-infile=1 en [mysql]: el cliente `mysql` tambien lo permite.
# bind-address local: Grafana corre en la misma VM, no hace falta exponer 3306.
CNF_NUEVO="${TMP_DIR}/psa1.cnf"
cat >"${CNF_NUEVO}" <<EOF
# Generado por 01_mysql.sh (PSA1). No editar a mano: se regenera en cada corrida.
[mysqld]
port=${MYSQL_PUERTO}
bind-address=127.0.0.1
character-set-server=utf8mb4
local_infile=1

[mysql]
local-infile=1
EOF
CNF_CAMBIO=0
mkdir -p "$(dirname "${MYSQL_CNF_PSA1}")"
if [[ ! -f "${MYSQL_CNF_PSA1}" ]] || ! cmp -s "${CNF_NUEVO}" "${MYSQL_CNF_PSA1}"; then
    install -m 644 "${CNF_NUEVO}" "${MYSQL_CNF_PSA1}"
    restorecon "${MYSQL_CNF_PSA1}" 2>/dev/null || true   # contexto SELinux correcto
    CNF_CAMBIO=1
    info "Configuracion escrita en ${MYSQL_CNF_PSA1}"
fi

# --- 4. Servicio: habilitar y arrancar (reinicia solo si la config cambio) ---
if servicio_activo "${MYSQL_SERVICIO}"; then
    if [[ "${CNF_CAMBIO}" -eq 1 ]]; then
        info "Reiniciando ${MYSQL_SERVICIO} para aplicar local_infile"
        systemctl restart "${MYSQL_SERVICIO}"
    fi
    systemctl enable "${MYSQL_SERVICIO}"
else
    info "Iniciando ${MYSQL_SERVICIO} (la primera vez inicializa los datos)"
    systemctl enable --now "${MYSQL_SERVICIO}"
fi

# Espera hasta 90 s a que el servidor acepte conexiones por el socket
LISTO=0
for _ in $(seq 1 90); do
    if mysqladmin -uroot ping >/dev/null 2>&1; then LISTO=1; break; fi
    sleep 1
done
[[ "${LISTO}" -eq 1 ]] || error "MySQL no responde tras 90 s (revisa: journalctl -u ${MYSQL_SERVICIO})"

# Comprobar que es MySQL de verdad y no MariaDB
VERSION_SQL="$(mysql -uroot -N -B -e 'SELECT VERSION()')"
[[ "${VERSION_SQL}" != *MariaDB* ]] || error "El servidor es MariaDB (${VERSION_SQL}); se requiere MySQL"
info "Servidor MySQL ${VERSION_SQL}"

# --- 5. Contrasenas (se generan una sola vez; si ya existen se reutilizan) ---
cred_generar "${CRED_MYSQL_ETL}"
cred_generar "${CRED_MYSQL_GRAFANA}"
CLAVE_ETL="$(cred_get "${CRED_MYSQL_ETL}")"
CLAVE_GRAFANA="$(cred_get "${CRED_MYSQL_GRAFANA}")"
[[ -n "${CLAVE_ETL}" && -n "${CLAVE_GRAFANA}" ]] || error "No se pudieron generar las contrasenas"

# --- 6. Base de datos y usuarios ---
# root entra por el socket Unix como root del sistema (sin clave en la linea de comandos).
# Las claves viajan por stdin (heredoc), nunca como argumentos visibles en `ps`.
# caching_sha2_password es el plugin por defecto de MySQL 8.4 (mysql_native_password
# viene deshabilitado). CREATE USER IF NOT EXISTS + ALTER USER deja la clave igual a la
# del archivo de credenciales aunque se corra varias veces.
info "Creando BD ${MYSQL_BD} y usuarios ${MYSQL_USUARIO_ETL} / ${MYSQL_USUARIO_GRAFANA}"
mysql -uroot <<EOF
CREATE DATABASE IF NOT EXISTS \`${MYSQL_BD}\` CHARACTER SET utf8mb4;

CREATE USER IF NOT EXISTS '${MYSQL_USUARIO_ETL}'@'localhost'
  IDENTIFIED WITH caching_sha2_password BY '${CLAVE_ETL}';
ALTER USER '${MYSQL_USUARIO_ETL}'@'localhost'
  IDENTIFIED WITH caching_sha2_password BY '${CLAVE_ETL}';
GRANT ALL PRIVILEGES ON \`${MYSQL_BD}\`.* TO '${MYSQL_USUARIO_ETL}'@'localhost';

CREATE USER IF NOT EXISTS '${MYSQL_USUARIO_GRAFANA}'@'localhost'
  IDENTIFIED WITH caching_sha2_password BY '${CLAVE_GRAFANA}';
ALTER USER '${MYSQL_USUARIO_GRAFANA}'@'localhost'
  IDENTIFIED WITH caching_sha2_password BY '${CLAVE_GRAFANA}';
GRANT SELECT ON \`${MYSQL_BD}\`.* TO '${MYSQL_USUARIO_GRAFANA}'@'localhost';

FLUSH PRIVILEGES;
EOF

# --- 7. Verificaciones ---
# 7.1 local_infile activo en el servidor
LOCAL_INFILE="$(mysql -uroot -N -B -e 'SELECT @@GLOBAL.local_infile')"
[[ "${LOCAL_INFILE}" == "1" ]] || error "local_infile no quedo activo (valor: ${LOCAL_INFILE})"

# 7.2 grafana_ro ve la BD (por socket y por TCP, que es como se conecta Grafana)
CNF_GRAFANA="${TMP_DIR}/grafana.cnf"
printf '[client]\nuser=%s\npassword=%s\n' "${MYSQL_USUARIO_GRAFANA}" "${CLAVE_GRAFANA}" >"${CNF_GRAFANA}"
chmod 600 "${CNF_GRAFANA}"
mysql --defaults-extra-file="${CNF_GRAFANA}" -N -B -e 'SHOW DATABASES' | grep -qx "${MYSQL_BD}" \
    || error "${MYSQL_USUARIO_GRAFANA} no ve la BD ${MYSQL_BD} (socket)"
mysql --defaults-extra-file="${CNF_GRAFANA}" -h 127.0.0.1 -P "${MYSQL_PUERTO}" -N -B -e 'SHOW DATABASES' \
    | grep -qx "${MYSQL_BD}" \
    || error "${MYSQL_USUARIO_GRAFANA} no ve la BD ${MYSQL_BD} (TCP 127.0.0.1:${MYSQL_PUERTO})"

# 7.3 grafana_ro solo puede leer: un CREATE TABLE tiene que ser rechazado
if mysql --defaults-extra-file="${CNF_GRAFANA}" -e "CREATE TABLE \`${MYSQL_BD}\`.prueba_ro (x INT)" 2>/dev/null; then
    mysql -uroot -e "DROP TABLE \`${MYSQL_BD}\`.prueba_ro"
    error "${MYSQL_USUARIO_GRAFANA} pudo crear una tabla: tiene mas privilegios de los debidos"
fi

ok "MySQL listo: ${MYSQL_BD}, usuarios ${MYSQL_USUARIO_ETL} y ${MYSQL_USUARIO_GRAFANA}, local_infile=1"
