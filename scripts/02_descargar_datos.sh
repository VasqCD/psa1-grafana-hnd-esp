#!/usr/bin/env bash
# ---------------------------------------------------------------
# 02_descargar_datos.sh : descarga las 4 fuentes oficiales con
# reintentos, las valida y deja todo en DIR_DESCARGAS.
#
# RESPALDO: si una descarga falla o no valida, el script NO se queda
# a medias ni falla: avisa, termina con exito y deja la marca
# ${DIR_DESCARGAS}/.usar_respaldo. El paso 3 (03_etl.sh) detecta esa
# marca y copia data/respaldo/*.csv. OJO: data/respaldo/ guarda los
# CSV LIMPIOS (salida del ETL), NO los archivos crudos descargados.
#
# SIN_DESCARGA=1 (flag --sin-descarga de install.sh) omite la
# descarga entera y deja la misma marca.
# ---------------------------------------------------------------
set -Eeuo pipefail
# shellcheck source=lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
activar_trap

check_root

MARCA="${DIR_DESCARGAS}/.usar_respaldo"
# Tamano minimo de un CSV (un HTML de error o un archivo vacio pesa menos)
TAMANO_MIN_CSV="${TAMANO_MIN_CSV:-1024}"

mkdir -p "${DIR_DESCARGAS}"

# --- 1. Modo sin descarga: solo se deja la marca de respaldo ---
if [[ "${SIN_DESCARGA:-0}" -eq 1 ]]; then
    touch "${MARCA}"
    aviso "Modo --sin-descarga: se usaran los CSV limpios de data/respaldo/"
    exit 0
fi

# --- 2. Validacion de un archivo descargado ---
# valida_archivo RUTA TIPO  (TIPO = zip | csv). Devuelve 0 si es valido.
valida_archivo() {
    local ruta="$1" tipo="$2" tam
    tam="$(stat -c %s "${ruta}")"
    if [[ "${tipo}" == "zip" ]]; then
        # ZIP del Banco Mundial: mas de 100 KB y que el ZIP abra bien
        [[ "${tam}" -ge "${TAMANO_MIN_ZIP}" ]] || { echo "ZIP muy pequeno (${tam} bytes)"; return 1; }
        unzip -tq "${ruta}" >/dev/null || { echo "unzip -t reporta ZIP danado"; return 1; }
    else
        # CSV: tamano minimo y que no sea una pagina HTML de error
        [[ "${tam}" -ge "${TAMANO_MIN_CSV}" ]] || { echo "CSV muy pequeno (${tam} bytes)"; return 1; }
        if head -c 512 "${ruta}" | grep -qi '<html\|<!doctype'; then
            echo "el CSV es una pagina HTML, no datos"
            return 1
        fi
    fi
}

# --- 3. Descarga de un archivo ---
# descargar URL ARCHIVO TIPO : baja a un .part y solo lo renombra si valida,
# asi un archivo a medias nunca queda con el nombre final.
descargar() {
    local url="$1" archivo="$2" tipo="$3"
    local destino="${DIR_DESCARGAS}/${archivo}"
    local parcial="${destino}.part"
    rm -f "${parcial}"
    echo ">>> curl ${url}"
    if ! curl -fL --retry "${CURL_REINTENTOS}" --retry-delay "${CURL_ESPERA}" \
              --connect-timeout 20 --max-time 300 -o "${parcial}" "${url}"; then
        echo "curl fallo para ${archivo}"
        rm -f "${parcial}"
        return 1
    fi
    if ! valida_archivo "${parcial}" "${tipo}"; then
        rm -f "${parcial}"
        return 1
    fi
    mv -f "${parcial}" "${destino}"
}

# --- 4. Las 4 fuentes (URL, archivo y tipo; todo viene de config.env) ---
FUENTES=(
    "${URL_WB_HND}|${ARCHIVO_WB_HND}|zip"
    "${URL_WB_ESP}|${ARCHIVO_WB_ESP}|zip"
    "${URL_IDH}|${ARCHIVO_IDH}|csv"
    "${URL_DEPTOS}|${ARCHIVO_DEPTOS}|csv"
)

info "Descargando ${#FUENTES[@]} fuentes oficiales a ${DIR_DESCARGAS}"
FILAS=()
FALLOS=0
for fuente in "${FUENTES[@]}"; do
    IFS='|' read -r url archivo tipo <<<"${fuente}"
    if descargar "${url}" "${archivo}" "${tipo}"; then
        estado="OK"
        tam="$(stat -c %s "${DIR_DESCARGAS}/${archivo}")"
    else
        estado="RESPALDO"
        tam="-"
        FALLOS=$((FALLOS + 1))
    fi
    FILAS+=("${archivo}|${tam}|${estado}")
done

# --- 5. Tabla resumen: archivo / tamano / estado ---
msg ""
msg "$(printf '  %-52s %12s  %s' ARCHIVO 'TAMANO(B)' ESTADO)"
for fila in "${FILAS[@]}"; do
    IFS='|' read -r archivo tam estado <<<"${fila}"
    msg "$(printf '  %-52s %12s  %s' "${archivo}" "${tam}" "${estado}")"
done
msg ""

# --- 6. Decision final: marca de respaldo si algo fallo ---
# Con un fallo se usa el respaldo completo: los CSV limpios de
# data/respaldo/ salen de las 4 fuentes juntas, no se mezclan.
if [[ "${FALLOS}" -gt 0 ]]; then
    touch "${MARCA}"
    aviso "${FALLOS} descarga(s) fallaron: el paso 3 usara data/respaldo/ (CSV limpios)"
else
    rm -f "${MARCA}"
    ok "Las 4 fuentes se descargaron y validaron"
fi
exit 0
