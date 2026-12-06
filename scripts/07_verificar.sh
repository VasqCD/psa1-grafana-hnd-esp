#!/usr/bin/env bash
# ---------------------------------------------------------------
# 07_verificar.sh : Pruebas automaticas de que todo quedo bien (Fase 8).
# Revisa servicios, puerto, conteos de MySQL, salud de Grafana, salud del
# datasource, cobertura de los 42 indicadores en el dashboard (por API) y que
# las consultas de todos los paneles respondan sin error.
# No se detiene en el primer fallo: corre todos los checks, imprime un resumen
# con [OK]/[FALLO] por check y sale con codigo distinto de 0 si algo fallo.
# ---------------------------------------------------------------
set -Eeuo pipefail
# shellcheck source=lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
activar_trap

check_root
command -v python3 >/dev/null || error "Se necesita python3 para leer el JSON de la API de Grafana"

URL_BASE="http://localhost:${GRAFANA_PUERTO}"
TMP_DIR="$(mktemp -d)"
trap 'rm -rf "${TMP_DIR}"' EXIT

# --- 1. Contadores y funciones de reporte ---
TOTAL=0
FALLOS=0
RESUMEN=()

# registrar ESTADO DESCRIPCION [DETALLE]: guarda y muestra el resultado de un check
registrar() {
    local estado="$1" desc="$2" detalle="${3:-}"
    TOTAL=$((TOTAL + 1))
    if [[ "${estado}" == "ok" ]]; then
        msg "${C_VERDE}[OK]${C_FIN}    ${desc}"
        RESUMEN+=("OK     ${desc}")
    else
        FALLOS=$((FALLOS + 1))
        msg "${C_ROJO}[FALLO]${C_FIN} ${desc}${detalle:+ -> ${detalle}}"
        RESUMEN+=("FALLO  ${desc}${detalle:+ -> ${detalle}}")
    fi
}

# comprobar DESCRIPCION COMANDO...: ok si el comando termina con codigo 0
comprobar() {
    local desc="$1"; shift
    if "$@" >>"${LOG_INSTALL}" 2>&1; then registrar ok "${desc}"; else registrar fallo "${desc}"; fi
}

# --- 2. Credenciales y clientes (la clave nunca va en la linea de comandos) ---
CLAVE_ADMIN="$(cred_get "${CRED_GRAFANA_ADMIN}")"
CLAVE_RO="$(cred_get "${CRED_MYSQL_GRAFANA}")"
[[ -n "${CLAVE_ADMIN}" ]] || error "No hay ${CRED_GRAFANA_ADMIN} en ${ARCHIVO_CREDENCIALES}: corre antes el paso 5"
[[ -n "${CLAVE_RO}" ]] || error "No hay ${CRED_MYSQL_GRAFANA} en ${ARCHIVO_CREDENCIALES}: corre antes el paso 1"

CNF_RO="${TMP_DIR}/ro.cnf"
printf '[client]\nuser=%s\npassword=%s\n' "${MYSQL_USUARIO_GRAFANA}" "${CLAVE_RO}" >"${CNF_RO}"
chmod 600 "${CNF_RO}"

# Consulta a MySQL como grafana_ro (solo lectura), sin cabecera
mysql_ro() {
    mysql --defaults-extra-file="${CNF_RO}" --default-character-set=utf8mb4 \
          -N -B -h "${MYSQL_HOST}" -P "${MYSQL_PUERTO}" -D "${MYSQL_BD}" -e "$1"
}

# Llamada a la API de Grafana como admin; las credenciales viajan por stdin (-K -)
curl_admin() {
    local ruta="$1"; shift
    printf 'user = "%s:%s"\n' "${GRAFANA_USUARIO_ADMIN}" "${CLAVE_ADMIN}" \
        | curl -sS --max-time 20 -K - "$@" "${URL_BASE}${ruta}"
}

# --- 3. Servicios y puerto ---
msg "${C_NEGRITA}Servicios y red${C_FIN}"
comprobar "Servicio ${MYSQL_SERVICIO} activo" servicio_activo "${MYSQL_SERVICIO}"
comprobar "Servicio ${GRAFANA_SERVICIO} activo" servicio_activo "${GRAFANA_SERVICIO}"
if ss -ltnH "sport = :${GRAFANA_PUERTO}" 2>/dev/null | grep -q .; then
    registrar ok "Puerto ${GRAFANA_PUERTO} escuchando"
else
    registrar fallo "Puerto ${GRAFANA_PUERTO} escuchando"
fi

# --- 4. Conteos de la base de datos (ESPERADO_* de config.env) ---
msg "${C_NEGRITA}Base de datos ${MYSQL_BD}${C_FIN}"
# contar_igual TABLA ESPERADO / contar_minimo TABLA MINIMO
contar() {
    local tabla="$1" op="$2" esperado="$3" real
    if ! real="$(mysql_ro "SELECT COUNT(*) FROM ${tabla}" 2>>"${LOG_INSTALL}")"; then
        registrar fallo "Filas en ${tabla} ${op} ${esperado}" "no se pudo consultar MySQL"
    elif [[ "${op}" == "==" && "${real}" -eq "${esperado}" ]] \
      || [[ "${op}" == ">=" && "${real}" -ge "${esperado}" ]]; then
        registrar ok "Filas en ${tabla}: ${real} (esperado ${op} ${esperado})"
    else
        registrar fallo "Filas en ${tabla}: ${real} (esperado ${op} ${esperado})"
    fi
}
contar indicador "==" "${ESPERADO_INDICADORES}"
contar pais "==" "${ESPERADO_PAISES}"
contar departamento "==" "${ESPERADO_DEPARTAMENTOS}"
contar poblacion_departamento "==" "${ESPERADO_DEPARTAMENTOS}"
contar valor_indicador ">=" "${ESPERADO_VALORES_MIN}"

# IDH 2023 (PLANTEAMIENTO.md Fase 5): HND 0.645 y ESP 0.918, leido de la vista v_series
for par in "HND:${ESPERADO_IDH_HND_2023}" "ESP:${ESPERADO_IDH_ESP_2023}"; do
    iso="${par%%:*}"; esperado="${par#*:}"
    if real="$(mysql_ro "SELECT ROUND(valor, 3) FROM v_series WHERE indicador='idh' AND anio=2023 AND iso3='${iso}'" 2>>"${LOG_INSTALL}")" \
       && [[ "${real}" == "${esperado}" ]]; then
        registrar ok "IDH 2023 ${iso} en v_series: ${real}"
    else
        registrar fallo "IDH 2023 ${iso} en v_series: ${real:-sin dato} (esperado ${esperado})"
    fi
done

# Firewall y SELinux (paso 6)
comprobar "Firewall: ${GRAFANA_PUERTO}/tcp abierto" firewall-cmd --query-port="${GRAFANA_PUERTO}/tcp"
MODO_SELINUX="$(getenforce 2>>"${LOG_INSTALL}" || true)"
if [[ "${MODO_SELINUX}" == "Enforcing" ]]; then
    registrar ok "SELinux en Enforcing"
else
    registrar fallo "SELinux en Enforcing" "getenforce: ${MODO_SELINUX:-sin respuesta}"
fi

# --- 5. Salud de Grafana y del datasource ---
msg "${C_NEGRITA}Grafana${C_FIN}"
SALUD="$(curl -sS --max-time 20 "${URL_BASE}/api/health" 2>>"${LOG_INSTALL}" || true)"
if grep -Eq '"database": *"ok"' <<<"${SALUD}"; then
    registrar ok "/api/health responde database ok"
else
    registrar fallo "/api/health responde database ok" "${SALUD:-sin respuesta}"
fi

SALUD_DS="$(curl_admin "/api/datasources/uid/${GRAFANA_DATASOURCE_UID}/health" 2>>"${LOG_INSTALL}" || true)"
if grep -Eq '"status": *"OK"' <<<"${SALUD_DS}"; then
    registrar ok "Datasource ${GRAFANA_DATASOURCE_UID} saludable (/health OK)"
else
    registrar fallo "Datasource ${GRAFANA_DATASOURCE_UID} saludable (/health OK)" "${SALUD_DS:-sin respuesta}"
fi

# --- 6. Dashboard: existe, cobertura de los 42 indicadores y consultas de los paneles ---
msg "${C_NEGRITA}Dashboard ${GRAFANA_DASHBOARD_UID}${C_FIN}"
DASH_JSON="${TMP_DIR}/dashboard.json"
BUSQUEDA="$(curl_admin "/api/search?query=Honduras" 2>>"${LOG_INSTALL}" || true)"
if grep -q "\"uid\": *\"${GRAFANA_DASHBOARD_UID}\"" <<<"${BUSQUEDA}"; then
    registrar ok "/api/search?query=Honduras encuentra el dashboard"
else
    registrar fallo "/api/search?query=Honduras encuentra el dashboard"
fi

# VERIFICAR_DASH_JSON (solo para pruebas): usa ese archivo {"dashboard": ...} en lugar de la
# API, p. ej. una copia a la que se le quito un panel, para probar que la cobertura falla.
if { [[ -n "${VERIFICAR_DASH_JSON:-}" ]] && cp "${VERIFICAR_DASH_JSON}" "${DASH_JSON}"; } \
   || { [[ -z "${VERIFICAR_DASH_JSON:-}" ]] \
        && curl_admin "/api/dashboards/uid/${GRAFANA_DASHBOARD_UID}" -f -o "${DASH_JSON}" 2>>"${LOG_INSTALL}"; }; then
    registrar ok "/api/dashboards/uid/${GRAFANA_DASHBOARD_UID} carga el dashboard"
    # Nombres de indicador segun la base de datos (la referencia de la cobertura)
    mysql_ro "SELECT i.nombre, i.titulo, c.nombre FROM indicador i JOIN categoria c ON c.id = i.categoria_id ORDER BY i.nombre" \
        >"${TMP_DIR}/indicadores.txt" 2>>"${LOG_INSTALL}" || true

    # Programa de Python: lee el JSON que devolvio la API (no el archivo del repo).
    # `cobertura`: un panel por indicador y el panel de departamentos.
    # `consultas`: ejecuta la consulta de cada panel con /api/ds/query y revisa errores.
    cat >"${TMP_DIR}/dash.py" <<'PY'
import base64, json, os, re, sys, urllib.request

modo, dash_json, lista = sys.argv[1], sys.argv[2], sys.argv[3]
dash = json.load(open(dash_json, encoding="utf-8"))["dashboard"]

def sin_acentos(t):
    import unicodedata
    return "".join(c for c in unicodedata.normalize("NFD", t)
                   if unicodedata.category(c) != "Mn").lower().strip()

def recorrer(lista_paneles, fila=None):
    """Recorre los paneles EN ORDEN devolviendo (titulo de la row actual, panel).
    Una row colapsada lleva sus paneles dentro de `panels`; una abierta, a continuacion."""
    for p in lista_paneles:
        if p.get("type") == "row":
            fila = p.get("title", "")
            yield fila, p
            for q in p.get("panels", []):
                yield fila, q
        else:
            yield fila, p

todos = [p for _, p in recorrer(dash.get("panels", []))]
# lista = TSV de la BD: nombre, titulo, categoria (una linea por indicador)
ind_bd = {}
for l in open(lista, encoding="utf-8"):
    c = l.rstrip("\n").split("\t")
    if len(c) == 3:
        ind_bd[c[0]] = (c[1], sin_acentos(c[2]))
esperados = list(ind_bd)

# Rows de categoria: solo los timeseries de estas rows cuentan como "panel del indicador".
# Los stats del Resumen, el IDH (panel obligatorio 3) y el Explorador no cuentan.
FILAS_CAT = {"economia", "demografia", "educacion", "infraestructura", "salud",
             "desarrollo humano"}

if modo == "cobertura":
    problemas = []
    por_ind = {}   # indicador -> paneles timeseries de rows de categoria que lo consultan
    n_ts = 0
    for fila, p in recorrer(dash.get("panels", [])):
        if sin_acentos(fila or "") not in FILAS_CAT or p.get("type") != "timeseries":
            continue
        n_ts += 1
        sqls = [t.get("rawSql", "") for t in p.get("targets", [])]
        nombres = {n for s in sqls for n in re.findall(r"indicador\s*=\s*'([A-Za-z0-9_]+)'", s)}
        if len(nombres) != 1:
            problemas.append(f"panel '{p.get('title')}' en row {fila} no consulta exactamente un indicador")
            continue
        por_ind.setdefault(nombres.pop(), []).append((fila, p.get("title")))
    for n in esperados:
        titulo, cat = ind_bd[n]
        paneles_n = por_ind.get(n, [])
        if len(paneles_n) != 1:
            problemas.append(f"{n}: {len(paneles_n)} paneles en las rows de categoria (se espera 1)")
        else:
            fila, tit = paneles_n[0]
            if tit != titulo:
                problemas.append(f"{n}: title '{tit}' distinto del titulo en BD '{titulo}'")
            if sin_acentos(fila) != cat:
                problemas.append(f"{n}: esta en la row '{fila}' y su categoria en BD es '{cat}'")
    sobrantes = sorted(n for n in por_ind if n not in ind_bd)
    if sobrantes:
        problemas.append("indicadores inexistentes en BD: " + ", ".join(sobrantes))
    if n_ts != len(esperados):
        problemas.append(f"timeseries en rows de categoria={n_ts}, se esperaban {len(esperados)}")
    depto = [p for p in todos if p.get("type") == "barchart"
             and any("poblacion_departamento" in t.get("rawSql", "") for t in p.get("targets", []))]
    if len(depto) != 1:
        problemas.append(f"paneles bar chart de departamentos={len(depto)} (se espera 1)")
    print(f"indicadores en BD={len(esperados)} timeseries de categoria={n_ts} "
          f"panel departamentos={len(depto)}")
    for m in problemas[:15]:
        print("  " + m)
    sys.exit(1 if problemas else 0)

if modo == "consultas":
    url, uid_ds = sys.argv[4], sys.argv[5]
    cred = base64.b64encode(f"{os.environ['G_USER']}:{os.environ['G_PASS']}".encode()).decode()
    desde = dash["time"]["from"].replace(".000Z", "Z")
    hasta = dash["time"]["to"].replace(".000Z", "Z")
    malos, n = [], 0
    # Paneles que pueden quedar legitimamente sin filas (titulo -> motivo). Vacia: con los
    # datos reales todos los paneles devuelven al menos un frame con valores.
    VACIOS_PERMITIDOS = {}
    for p in todos:
        for t in p.get("targets", []):
            sql = t.get("rawSql")
            if not sql:
                continue
            sql = sql.replace("$indicador", esperados[0])  # variable del Explorador
            cuerpo = {"from": desde, "to": hasta, "queries": [{
                "refId": "A", "datasource": {"type": "mysql", "uid": uid_ds},
                "rawSql": sql, "format": t.get("format", "table"), "maxDataPoints": 1000}]}
            req = urllib.request.Request(url + "/api/ds/query", json.dumps(cuerpo).encode(),
                {"Content-Type": "application/json", "Authorization": "Basic " + cred})
            n += 1
            try:
                r = json.load(urllib.request.urlopen(req, timeout=30))["results"]["A"]
                if r.get("error"):
                    malos.append(f"{p['title']}: {r['error']}")
                else:
                    # Debe haber al menos un frame con al menos un valor (0 filas = fallo)
                    con_datos = any(col for fr in r.get("frames", [])
                                    for col in fr.get("data", {}).get("values", []))
                    if not con_datos and p["title"] not in VACIOS_PERMITIDOS:
                        malos.append(f"{p['title']}: la consulta devolvio 0 filas")
            except Exception as e:  # cualquier fallo HTTP o de red cuenta como error
                malos.append(f"{p['title']}: {e}")
    print(f"consultas ejecutadas={n} con error={len(malos)}")
    for m in malos[:10]:
        print("  " + m)
    sys.exit(1 if malos or n == 0 else 0)
PY
    if SALIDA="$(python3 "${TMP_DIR}/dash.py" cobertura "${DASH_JSON}" "${TMP_DIR}/indicadores.txt" 2>>"${LOG_INSTALL}")"; then
        registrar ok "Cobertura: un panel por cada uno de los ${ESPERADO_INDICADORES} indicadores y panel de departamentos"
    else
        registrar fallo "Cobertura de indicadores y panel de departamentos" "$(tr '\n' ' ' <<<"${SALIDA}")"
    fi
    log "cobertura: ${SALIDA}"

    if SALIDA="$(G_USER="${GRAFANA_USUARIO_ADMIN}" G_PASS="${CLAVE_ADMIN}" \
            python3 "${TMP_DIR}/dash.py" consultas "${DASH_JSON}" "${TMP_DIR}/indicadores.txt" \
            "${URL_BASE}" "${GRAFANA_DATASOURCE_UID}" 2>>"${LOG_INSTALL}")"; then
        registrar ok "Consultas de los paneles sin error (/api/ds/query): ${SALIDA%%$'\n'*}"
    else
        registrar fallo "Consultas de los paneles sin error (/api/ds/query)" "$(tr '\n' ' ' <<<"${SALIDA}")"
    fi
else
    registrar fallo "/api/dashboards/uid/${GRAFANA_DASHBOARD_UID} carga el dashboard"
fi

# --- 7. Resumen final ---
IP="$(hostname -I 2>/dev/null | awk '{print $1}')"
msg ""
msg "${C_NEGRITA}===== Resumen de la verificacion =====${C_FIN}"
for linea in "${RESUMEN[@]}"; do msg "  ${linea}"; done
msg ""
msg "URL de Grafana : http://${IP:-localhost}:${GRAFANA_PUERTO}  (dashboard: /d/${GRAFANA_DASHBOARD_UID})"
msg "Usuario        : ${GRAFANA_USUARIO_ADMIN}"
msg "Credenciales   : ${ARCHIVO_CREDENCIALES} (claves ${CRED_GRAFANA_ADMIN}, ${CRED_MYSQL_ETL}, ${CRED_MYSQL_GRAFANA})"
if ((FALLOS > 0)); then
    msg "${C_ROJO}${FALLOS} de ${TOTAL} checks fallaron${C_FIN}. Detalle en ${LOG_INSTALL}"
    exit 1
fi
msg "${C_VERDE}Los ${TOTAL} checks pasaron${C_FIN}"
