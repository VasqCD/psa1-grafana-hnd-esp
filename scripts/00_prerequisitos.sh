#!/usr/bin/env bash
# ---------------------------------------------------------------
# 00_prerequisitos.sh : verifica Rocky, instala SOLO los paquetes base
# que necesitan los pasos siguientes y crea los directorios de trabajo.
# No hace "dnf update" completo: el laboratorio solo toca lo minimo.
# Es idempotente: si todo ya esta, no llama a dnf ni cambia nada.
# ---------------------------------------------------------------
set -Eeuo pipefail
# shellcheck source=lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
activar_trap

# --- 1. Verificaciones de entorno: root y Rocky Linux ---
# (install.sh ya las hace, se repiten para poder correr el script solo)
check_root
check_rocky
info "Rocky Linux ${ROCKY_MAYOR} detectado"

# --- 2. Paquetes base ---
#  curl + ca-certificates : descargar las fuentes por HTTPS (paso 2)
#  unzip                  : validar los ZIP del Banco Mundial (paso 2)
#  python3, python3-pip   : venv y pandas para el ETL (paso 3)
#  openssl                : generar contrasenas aleatorias (pasos 1 y 5)
#  tar                    : descomprimir paquetes/respaldos si hace falta
PAQUETES=(curl ca-certificates unzip python3 python3-pip openssl tar)

# Se revisa cuales faltan con rpm: asi, en la segunda corrida no se
# invoca dnf (mas rapido y sin chocar con otro dnf en ejecucion).
FALTANTES=()
for p in "${PAQUETES[@]}"; do
    if paquete_instalado "$p"; then
        echo "ya instalado: $p"
    else
        FALTANTES+=("$p")
    fi
done

if [[ ${#FALTANTES[@]} -gt 0 ]]; then
    info "Instalando paquetes base: ${FALTANTES[*]}"
    # Si otro proceso tiene el bloqueo de dnf, se espera y se reintenta.
    instalado=0
    for intento in 1 2 3 4 5; do
        if dnf -y install "${FALTANTES[@]}"; then
            instalado=1
            break
        fi
        aviso "dnf fallo o esta ocupado (intento ${intento}/5), reintentando en 15 s"
        sleep 15
    done
    [[ ${instalado} -eq 1 ]] || error "No se pudieron instalar: ${FALTANTES[*]}"
else
    info "Paquetes base ya instalados"
fi

# --- 3. Directorios de trabajo (rutas siempre desde config.env) ---
# descargas = datos crudos, salida = CSV limpios. El venv lo crea el paso 3.
install -d -m 755 "${PSA1_HOME}" "${DIR_DESCARGAS}" "${DIR_SALIDA}"
echo "directorios listos: ${PSA1_HOME} ${DIR_DESCARGAS} ${DIR_SALIDA}"

# --- 4. Comprobacion final: python3 debe poder crear entornos virtuales ---
python3 -c 'import venv, ensurepip' \
    || error "python3 no trae los modulos venv/ensurepip (revisa python3 y python3-pip)"
ok "Prerequisitos listos (python3 $(python3 -c 'import platform; print(platform.python_version())'))"
