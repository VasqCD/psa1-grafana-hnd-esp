#!/usr/bin/env python3
"""generar_dashboard.py : genera grafana/dashboards/hnd_esp.json (Fase 7).

Lee los indicadores de la tabla `indicador` de MySQL (ejecutando el cliente `mysql`
por subprocess, sin conectores de Python) y, si MySQL no responde o se pide con
--solo-csv, del respaldo data/respaldo/catalogo_indicadores.csv. Crea UN panel por
indicador, asi es imposible omitir uno. Solo usa la libreria estandar.

Ejemplos:
  python3 etl/generar_dashboard.py                       # MySQL (cliente por defecto) o respaldo
  python3 etl/generar_dashboard.py --mysql-cnf /root/x.cnf
  python3 etl/generar_dashboard.py --solo-csv --salida /tmp/hnd_esp.json
  python3 etl/generar_dashboard.py --mysql-cnf x.cnf --estricto   # falla si MySQL falla
"""
import argparse
import csv
import json
import re
import subprocess
import sys
import unicodedata
from pathlib import Path

REPO = Path(__file__).resolve().parent.parent

# Orden de las categorias en el dashboard (clave sin acentos, en minusculas)
ORDEN_CATEGORIAS = ["economia", "demografia", "educacion", "infraestructura", "salud",
                    "desarrollo humano"]

# Indicadores del Resumen: (nombre, etiqueta corta)
RESUMEN = [("pib_usd", "PIB"), ("pib_per_capita_usd", "PIB per cápita"), ("idh", "IDH"),
           ("poblacion_total", "Población"), ("internet_usuarios_pct", "Internet"),
           ("electricidad_total_pct", "Electricidad")]

# Componentes del IDH (panel obligatorio 3)
COMPONENTES_IDH = ["idh_esperanza_vida", "idh_anios_esperados_escolaridad",
                   "idh_anios_promedio_escolaridad", "idh_ingreso_per_capita_ppa"]

PAISES = {"Honduras": "blue", "España": "red"}  # colores fijos por nombre de serie


def sin_acentos(texto):
    """Quita acentos y pasa a minusculas (para comparar categorias)."""
    t = unicodedata.normalize("NFD", texto)
    return "".join(c for c in t if unicodedata.category(c) != "Mn").lower().strip()


# ---------------------------------------------------------------------------
# Lectura de indicadores
# ---------------------------------------------------------------------------
CONSULTA_INDICADORES = (
    "SELECT i.nombre, i.titulo, IFNULL(i.descripcion,''), IFNULL(i.unidad,''), "
    "c.nombre, f.nombre, i.codigo "
    "FROM indicador i JOIN categoria c ON c.id = i.categoria_id "
    "JOIN fuente f ON f.id = i.fuente_id ORDER BY i.id"
)


def leer_mysql(cnf, bd, binario):
    """Ejecuta el CLI mysql y devuelve la lista de indicadores (dicts)."""
    cmd = [binario]
    if cnf:
        cmd.append(f"--defaults-extra-file={cnf}")  # debe ser la primera opcion
    cmd += ["--batch", "--raw", "--skip-column-names", "--default-character-set=utf8mb4",
            "-D", bd, "-e", CONSULTA_INDICADORES]
    res = subprocess.run(cmd, capture_output=True, text=True, encoding="utf-8", timeout=60)
    if res.returncode != 0:
        raise RuntimeError(res.stderr.strip() or f"mysql salio con codigo {res.returncode}")
    filas = []
    for linea in res.stdout.splitlines():
        p = linea.split("\t")
        if len(p) != 7:
            raise RuntimeError(f"fila inesperada del cliente mysql: {linea!r}")
        filas.append(dict(nombre=p[0], titulo=p[1], descripcion=p[2], unidad=p[3],
                          categoria=p[4], fuente=p[5], codigo=p[6]))
    if not filas:
        raise RuntimeError("la tabla indicador esta vacia")
    return filas


def leer_seed_sql(ruta):
    """Extrae (nombre -> titulo, descripcion) de sql/04_seed_indicadores.sql."""
    seed = {}
    if not ruta.is_file():
        return seed
    # Cada fila: ('nombre', 'titulo', 'descripcion', 'termino' | NULL),
    patron = re.compile(r"^\(\s*'((?:[^'\\]|''|\\.)*)'\s*,\s*'((?:[^'\\]|''|\\.)*)'\s*,"
                        r"\s*'((?:[^'\\]|''|\\.)*)'\s*,", re.M)
    for m in patron.finditer(ruta.read_text(encoding="utf-8")):
        n, t, d = (g.replace("''", "'").replace("\\'", "'") for g in m.groups())
        seed[n] = (t, d)
    return seed


def leer_csv(ruta_catalogo, ruta_seed, ruta_largo):
    """Respaldo sin MySQL: catalogo CSV + titulos del seed SQL + datos del CSV largo.

    El catalogo trae 40 indicadores; los 2 calculados (balanza comercial) solo estan en
    el CSV largo, de donde se toma categoria, unidad y fuente. El orden es el del seed.
    """
    seed = leer_seed_sql(ruta_seed)
    largo = {}
    if ruta_largo and Path(ruta_largo).is_file():
        with open(ruta_largo, encoding="utf-8", newline="") as f:
            for r in csv.DictReader(f):
                largo.setdefault(r["indicador"], r)
    cat = {}
    with open(ruta_catalogo, encoding="utf-8-sig", newline="") as f:
        for r in csv.DictReader(f):
            cat[r["indicador"]] = r
    nombres = [n for n in seed if n in cat or n in largo]
    nombres += [n for n in list(cat) + list(largo) if n not in nombres]
    filas = []
    for n in dict.fromkeys(nombres):
        c, lg = cat.get(n, {}), largo.get(n, {})
        titulo, desc = seed.get(n, (n.replace("_", " ").capitalize(),
                                    c.get("descripcion_original", "")))
        filas.append(dict(nombre=n, titulo=titulo, descripcion=desc,
                          unidad=c.get("unidad") or lg.get("unidad", ""),
                          categoria=c.get("categoria") or lg.get("categoria", ""),
                          fuente=lg.get("fuente", "Banco Mundial WDI"),
                          codigo=c.get("codigo") or lg.get("codigo", "")))
    if not filas:
        raise RuntimeError(f"catalogo vacio: {ruta_catalogo}")
    return filas


# ---------------------------------------------------------------------------
# Piezas del JSON de Grafana (schemaVersion 42, probado con la version instalada)
# ---------------------------------------------------------------------------
def unidad_grafana(unidad):
    """currencyUSD para USD, percent para %, short para el resto."""
    u = unidad.strip()
    if u.upper().startswith("USD"):
        return "currencyUSD"
    if "%" in u:
        return "percent"
    return "short"


class Constructor:
    """Va armando los paneles con ids y posiciones (gridPos) consecutivos."""

    def __init__(self, ds_uid):
        self.ds = {"type": "mysql", "uid": ds_uid}
        self.paneles = []
        self.y = 0       # fila actual
        self.x = 0       # columna actual
        self.alto_fila = 0
        self._id = 0

    def _nuevo_id(self):
        self._id += 1
        return self._id

    def fila(self, titulo):
        """Row (no colapsada). Cierra la linea de paneles actual."""
        self._cerrar_linea()
        self.paneles.append({"id": self._nuevo_id(), "type": "row", "title": titulo,
                             "collapsed": False, "panels": [],
                             "gridPos": {"h": 1, "w": 24, "x": 0, "y": self.y}})
        self.y += 1

    def _cerrar_linea(self):
        if self.x:
            self.y += self.alto_fila
            self.x, self.alto_fila = 0, 0

    def agregar(self, panel, w, h):
        """Coloca el panel a la derecha del anterior; salta de linea si no cabe."""
        if self.x + w > 24:
            self._cerrar_linea()
        panel["id"] = self._nuevo_id()
        panel["gridPos"] = {"h": h, "w": w, "x": self.x, "y": self.y}
        panel["datasource"] = dict(self.ds)
        for t in panel["targets"]:
            t["datasource"] = dict(self.ds)
        self.paneles.append(panel)
        self.x += w
        self.alto_fila = max(self.alto_fila, h)
        if self.x >= 24:
            self._cerrar_linea()

    def cerrar(self):
        self._cerrar_linea()


def objetivo(sql, formato="time_series", ref="A"):
    return {"refId": ref, "editorMode": "code", "format": formato, "rawQuery": True,
            "rawSql": sql}


def overrides_paises():
    """Un override por nombre de serie: Honduras azul, Espana rojo."""
    return [{"matcher": {"id": "byName", "options": pais},
             "properties": [{"id": "color", "value": {"mode": "fixed", "fixedColor": color}}]}
            for pais, color in PAISES.items()]


def sql_serie(nombre):
    # Consulta tipo de PLANTEAMIENTO.md Fase 7; solo cambia el nombre del indicador
    return ("SELECT fecha AS time, pais AS metric, valor AS value FROM v_series "
            f"WHERE indicador = '{nombre}' AND $__timeFilter(fecha) ORDER BY fecha")


def panel_serie(titulo, descripcion, sql, unidad, decimales=None):
    """Time series con una linea por pais y colores fijos."""
    defaults = {
        "unit": unidad,
        "color": {"mode": "palette-classic"},
        "custom": {"drawStyle": "line", "lineInterpolation": "linear", "lineWidth": 2,
                   "fillOpacity": 8, "showPoints": "auto", "pointSize": 5, "spanNulls": True,
                   "axisPlacement": "auto", "gradientMode": "none"},
    }
    if decimales is not None:
        defaults["decimals"] = decimales
    return {"type": "timeseries", "title": titulo, "description": descripcion,
            "targets": [objetivo(sql)],
            "fieldConfig": {"defaults": defaults, "overrides": overrides_paises()},
            "options": {"legend": {"displayMode": "list", "placement": "bottom",
                                   "showLegend": True},
                        "tooltip": {"mode": "multi", "sort": "none"}}}


def descripcion_panel(ind):
    return f"{ind['descripcion']} Fuente: {ind['fuente']}."


def panel_stat(ind, etiqueta):
    sql = ("SELECT fecha AS time, pais AS metric, valor AS value FROM v_ultimo_valor "
           f"WHERE indicador = '{ind['nombre']}'")
    desc = descripcion_panel(ind) + " Muestra el ultimo anio con dato de cada pais."
    return {"type": "stat", "title": f"{etiqueta} (último dato)", "description": desc,
            "targets": [objetivo(sql)],
            "fieldConfig": {"defaults": {"unit": unidad_grafana(ind["unidad"]),
                                         "color": {"mode": "fixed", "fixedColor": "text"},
                                         "decimals": 3 if ind["nombre"] == "idh" else 2},
                            "overrides": overrides_paises()},
            "options": {"reduceOptions": {"calcs": ["lastNotNull"], "fields": "",
                                          "values": False},
                        "colorMode": "value", "graphMode": "none", "textMode": "value_and_name",
                        "justifyMode": "auto", "orientation": "vertical"}}


def construir(indicadores, ds_uid, uid):
    """Arma el dashboard completo a partir de la lista de indicadores."""
    por_nombre = {i["nombre"]: i for i in indicadores}
    b = Constructor(ds_uid)

    # ---- Row 0: Resumen ----
    b.fila("Resumen")
    for nombre, etiqueta in RESUMEN:
        if nombre in por_nombre:
            b.agregar(panel_stat(por_nombre[nombre], etiqueta), 4, 5)
    sql_tabla = ("SELECT categoria AS `Categoría`, titulo AS `Indicador`, pais AS `País`, "
                 "anio AS `Año`, valor AS `Valor`, unidad AS `Unidad` FROM v_ultimo_valor "
                 "ORDER BY categoria, indicador, pais")
    b.agregar({"type": "table", "title": "Último valor de los indicadores",
               "description": "Último año con dato de cada indicador y país (vista v_ultimo_valor).",
               "targets": [objetivo(sql_tabla, "table")],
               "fieldConfig": {"defaults": {"custom": {"align": "auto", "filterable": True},
                                            "decimals": 3},
                               "overrides": [{"matcher": {"id": "byName", "options": "Año"},
                                              "properties": [{"id": "decimals", "value": 0},
                                                             {"id": "custom.align",
                                                              "value": "left"}]}]},
               "options": {"showHeader": True, "cellHeight": "sm",
                           "footer": {"show": False}}}, 24, 12)

    # ---- Row 1: Panel obligatorio 1, poblacion por departamento ----
    b.fila("Panel obligatorio 1: Población por departamento")
    sql_dep = ("SELECT d.nombre AS departamento, p.poblacion AS poblacion "
               "FROM poblacion_departamento p JOIN departamento d ON d.codigo = p.departamento_codigo "
               "WHERE p.anio = (SELECT MAX(anio) FROM poblacion_departamento) "
               "ORDER BY p.poblacion DESC")
    desc_dep = ("Población de los 18 departamentos de Honduras, de mayor a menor. "
                "Fuente: OCHA/HDX, proyección de población 2024 (tabla poblacion_departamento).")
    b.agregar({"type": "barchart", "title": "Población por departamento (mayor a menor)",
               "description": desc_dep, "targets": [objetivo(sql_dep, "table")],
               "fieldConfig": {"defaults": {"unit": "short", "color": {"mode": "fixed",
                                                                        "fixedColor": "blue"},
                                            "custom": {"fillOpacity": 80, "lineWidth": 1}},
                               "overrides": []},
               "options": {"orientation": "horizontal", "xField": "departamento",
                           "showValue": "always", "stacking": "none", "barWidth": 0.8,
                           "legend": {"showLegend": False, "displayMode": "list",
                                      "placement": "bottom"},
                           "tooltip": {"mode": "single", "sort": "none"}}}, 12, 16)
    sql_pie = ("SELECT d.nombre AS departamento, p.poblacion AS poblacion "
               "FROM poblacion_departamento p JOIN departamento d ON d.codigo = p.departamento_codigo "
               "WHERE p.anio = (SELECT MAX(anio) FROM poblacion_departamento) "
               "ORDER BY p.poblacion DESC")
    b.agregar({"type": "piechart", "title": "Participación por departamento",
               "description": desc_dep, "targets": [objetivo(sql_pie, "table")],
               "fieldConfig": {"defaults": {"unit": "short",
                                            "color": {"mode": "palette-classic"}},
                               "overrides": []},
               "options": {"pieType": "pie", "reduceOptions": {"calcs": [],
                                                               "fields": "/^poblacion$/",
                                                               "values": True},
                           "displayLabels": ["percent"], "tooltip": {"mode": "single"},
                           "legend": {"showLegend": True, "displayMode": "table",
                                      "placement": "right", "values": ["percent"]}}}, 12, 8)
    sql_tab = ("SELECT d.nombre AS `Departamento`, p.poblacion AS `Población`, "
               "p.mujeres AS `Mujeres`, p.hombres AS `Hombres`, "
               "ROUND(100 * p.poblacion / SUM(p.poblacion) OVER (), 2) AS `% nacional` "
               "FROM poblacion_departamento p JOIN departamento d ON d.codigo = p.departamento_codigo "
               "WHERE p.anio = (SELECT MAX(anio) FROM poblacion_departamento) "
               "ORDER BY p.poblacion DESC")
    b.agregar({"type": "table", "title": "Población y porcentaje nacional por departamento",
               "description": desc_dep, "targets": [objetivo(sql_tab, "table")],
               "fieldConfig": {"defaults": {"custom": {"align": "auto"}},
                               "overrides": [
                                   {"matcher": {"id": "byName", "options": "% nacional"},
                                    "properties": [{"id": "unit", "value": "percent"},
                                                   {"id": "decimals", "value": 2}]},
                                   {"matcher": {"id": "byRegexp",
                                                "options": "Población|Mujeres|Hombres"},
                                    "properties": [{"id": "unit", "value": "locale"},
                                                   {"id": "decimals", "value": 0}]}]},
               "options": {"showHeader": True, "cellHeight": "sm", "footer": {"show": False}}},
              12, 8)

    # ---- Row 2: Panel obligatorio 2, composicion del PIB ----
    b.fila("Panel obligatorio 2: Composición del PIB")
    desc_pib = ("Participación de agricultura, industria y servicios en el PIB (% del PIB), "
                "apiladas por año. Fuente: Banco Mundial WDI. España no tiene composición "
                "antes de 1995.")
    for pais in ("Honduras", "España"):
        sql = ("SELECT CAST(anio AS CHAR) AS anio, agricultura, industria, servicios "
               f"FROM v_composicion_pib WHERE pais = '{pais}' AND agricultura IS NOT NULL "
               "ORDER BY anio")
        b.agregar({"type": "barchart", "title": f"Composición del PIB: {pais} (% del PIB)",
                   "description": desc_pib, "targets": [objetivo(sql, "table")],
                   "fieldConfig": {"defaults": {"unit": "percent", "decimals": 1,
                                                "custom": {"fillOpacity": 90, "lineWidth": 0}},
                                   "overrides": [
                                       _color_serie("agricultura", "green"),
                                       _color_serie("industria", "orange"),
                                       _color_serie("servicios", "purple")]},
                   "options": {"orientation": "vertical", "xField": "anio",
                               "stacking": "normal", "showValue": "never", "barWidth": 0.9,
                               "xTickLabelRotation": -45, "xTickLabelSpacing": 100,
                               "legend": {"showLegend": True, "displayMode": "list",
                                          "placement": "bottom"},
                               "tooltip": {"mode": "multi", "sort": "none"}}}, 12, 10)

    # ---- Row 3: Panel obligatorio 3, evolucion del IDH ----
    b.fila("Panel obligatorio 3: Evolución del IDH")
    idh = por_nombre.get("idh")
    if idh:
        b.agregar(panel_serie(idh["titulo"] + ": Honduras vs España", descripcion_panel(idh),
                              sql_serie("idh"), "short", 3), 24, 9)
    for nombre in COMPONENTES_IDH:
        if nombre in por_nombre:
            i = por_nombre[nombre]
            b.agregar(panel_serie(f"Componente del IDH: {i['titulo']}", descripcion_panel(i),
                                  sql_serie(nombre), unidad_grafana(i["unidad"])), 12, 8)

    # ---- Rows 4 a 9: una row por categoria, un panel por indicador ----
    categorias = {}
    for i in indicadores:
        categorias.setdefault(i["categoria"], []).append(i)

    def clave_orden(cat):
        k = sin_acentos(cat)
        return ORDEN_CATEGORIAS.index(k) if k in ORDEN_CATEGORIAS else len(ORDEN_CATEGORIAS)

    for cat in sorted(categorias, key=clave_orden):
        b.fila(cat)
        for i in categorias[cat]:
            b.agregar(panel_serie(i["titulo"], descripcion_panel(i), sql_serie(i["nombre"]),
                                  unidad_grafana(i["unidad"])), 12, 8)

    # ---- Row 10: Explorador ----
    b.fila("Explorador")
    sql_exp = ("SELECT fecha AS time, pais AS metric, valor AS value FROM v_series "
               "WHERE indicador = '$indicador' AND $__timeFilter(fecha) ORDER BY fecha")
    b.agregar(panel_serie("Explorador: $indicador",
                          "Elige un indicador en la lista de arriba ($indicador). "
                          "La definición de cada indicador está en su panel de la categoría.",
                          sql_exp, "short"), 24, 10)
    b.cerrar()

    primero = "pib_usd" if "pib_usd" in por_nombre else indicadores[0]["nombre"]
    variable = {"name": "indicador", "label": "Indicador", "type": "query",
                "datasource": dict(b.ds), "query": "SELECT nombre FROM indicador",
                "definition": "SELECT nombre FROM indicador", "refresh": 1, "sort": 0,
                "multi": False, "includeAll": False, "hide": 0,
                "current": {"text": primero, "value": primero}, "options": []}
    return {
        "id": None, "uid": uid, "title": "Fundamentos Socioeconómicos: Honduras vs España",
        "description": "Honduras vs España: indicadores socioeconómicos (Banco Mundial, PNUD, OCHA).",
        "tags": ["psa1", "honduras", "espana", "socioeconomico"],
        "timezone": "utc", "editable": True, "graphTooltip": 1, "refresh": "",
        "schemaVersion": 42, "version": 1, "fiscalYearStartMonth": 0, "weekStart": "",
        "time": {"from": "1980-01-01T00:00:00.000Z", "to": "2025-12-31T23:59:59.000Z"},
        "timepicker": {}, "annotations": {"list": []}, "links": [],
        "templating": {"list": [variable]}, "panels": b.paneles,
    }


def _color_serie(nombre, color):
    return {"matcher": {"id": "byName", "options": nombre},
            "properties": [{"id": "color", "value": {"mode": "fixed", "fixedColor": color}}]}


def main():
    ap = argparse.ArgumentParser(description="Genera el JSON del dashboard de Grafana.")
    ap.add_argument("--salida", default=str(REPO / "grafana" / "dashboards" / "hnd_esp.json"))
    ap.add_argument("--csv-catalogo", default=str(REPO / "data" / "respaldo" /
                                                  "catalogo_indicadores.csv"))
    ap.add_argument("--csv-largo", default=str(REPO / "data" / "respaldo" /
                                               "grafana_hnd_esp_largo.csv"),
                    help="CSV largo (solo respaldo): aporta la fuente de cada indicador")
    ap.add_argument("--seed-sql", default=str(REPO / "sql" / "04_seed_indicadores.sql"),
                    help="SQL con titulos y descripciones (solo respaldo)")
    ap.add_argument("--mysql-cnf", default=None,
                    help="archivo --defaults-extra-file del cliente mysql (usuario y clave)")
    ap.add_argument("--mysql-bin", default="mysql")
    ap.add_argument("--bd", default="socioeconomico")
    ap.add_argument("--solo-csv", action="store_true", help="no consultar MySQL, usar el CSV")
    ap.add_argument("--estricto", action="store_true",
                    help="si MySQL falla, salir con codigo 1 en vez de caer al CSV de respaldo")
    ap.add_argument("--datasource-uid", default="psa1-mysql")
    ap.add_argument("--uid", default="psa1-hnd-esp")
    a = ap.parse_args()

    fuente = None
    indicadores = None
    if not a.solo_csv:
        try:
            indicadores = leer_mysql(a.mysql_cnf, a.bd, a.mysql_bin)
            fuente = "MySQL"
        except (RuntimeError, OSError, subprocess.SubprocessError) as e:
            if a.estricto:
                print(f"ERROR: no se pudo leer MySQL ({e}) y se pidio --estricto.",
                      file=sys.stderr)
                sys.exit(1)
            print(f"AVISO: no se pudo leer MySQL ({e}); se usa el respaldo CSV.", file=sys.stderr)
    if indicadores is None:
        indicadores = leer_csv(a.csv_catalogo, Path(a.seed_sql), a.csv_largo)
        fuente = "CSV de respaldo"

    # Orden de presentacion: el de la tabla de PLANTEAMIENTO.md (seed SQL); los que no esten
    # en el seed van al final en el orden en que llegaron (en MySQL, el orden de carga).
    orden = list(leer_seed_sql(Path(a.seed_sql)))
    indicadores.sort(key=lambda i: orden.index(i["nombre"]) if i["nombre"] in orden
                     else len(orden))

    dash = construir(indicadores, a.datasource_uid, a.uid)
    salida = Path(a.salida)
    salida.parent.mkdir(parents=True, exist_ok=True)
    # newline="\n": mismo resultado byte a byte en Linux y en Windows
    with open(salida, "w", encoding="utf-8", newline="\n") as f:
        f.write(json.dumps(dash, ensure_ascii=False, indent=2) + "\n")
    n_series = sum(1 for p in dash["panels"] if p["type"] == "timeseries")
    print(f"OK: {salida} ({len(indicadores)} indicadores desde {fuente}, "
          f"{len(dash['panels'])} elementos, {n_series} paneles de serie)")


if __name__ == "__main__":
    main()
