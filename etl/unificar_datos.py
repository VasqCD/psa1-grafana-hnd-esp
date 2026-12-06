"""
unificar_datos.py
Une Honduras + España en un solo CSV para Grafana.

Entrada (pon todo en la carpeta "descargas" junto a este script):
  - Los ZIP del Banco Mundial (HND y ESP), tal cual se descargan
      API_HND_DS2_es_csv_v2_*.zip / API_ESP_DS2_*.zip   (cualquier nombre .zip sirve)
  - HDR25_Composite_indices_complete_time_series.csv   (PNUD, IDH)
  - hnd_admpop_adm1_2024.csv                            (HDX, opcional)

Salida (carpeta "salida"):
  - grafana_hnd_esp_largo.csv   -> UNO para Grafana: fecha, iso3, pais, indicador, categoria, unidad, valor
  - grafana_hnd_esp_ancho.csv   -> una fila por pais-año, una columna por indicador (para tablas/Excel)
  - poblacion_departamentos_hnd.csv
  - catalogo_indicadores.csv     -> que significa cada codigo

Uso:
  pip install pandas
  python unificar_datos.py              (solo los indicadores del proyecto)
  python unificar_datos.py --todos      (TODOS los ~1500 indicadores del Banco Mundial)
"""
import argparse, sys, io, re, zipfile, pathlib
import pandas as pd

# Rutas por argumento (por defecto, carpetas junto al script como antes):
#   python unificar_datos.py --entrada /opt/psa1/descargas --salida /opt/psa1/salida
BASE = pathlib.Path(__file__).resolve().parent
_ap = argparse.ArgumentParser(description="Unifica Honduras + España para Grafana")
_ap.add_argument("--entrada", default=str(BASE / "descargas"), help="carpeta con las descargas")
_ap.add_argument("--salida", default=str(BASE / "salida"), help="carpeta de los CSV limpios")
_ap.add_argument("--todos", action="store_true", help="todos los indicadores del Banco Mundial")
_args = _ap.parse_args()
ENTRADA = pathlib.Path(_args.entrada)
SALIDA = pathlib.Path(_args.salida)
SALIDA.mkdir(parents=True, exist_ok=True)
PAISES = {"HND": "Honduras", "ESP": "España"}
ANIO_MIN, ANIO_MAX = 1980, 2025
TODOS = _args.todos

# codigo -> (nombre corto, categoria, unidad)
INDICADORES = {
    # Economia
    "NY.GDP.MKTP.CD":    ("pib_usd", "Economía", "USD corrientes"),
    "NY.GDP.PCAP.CD":    ("pib_per_capita_usd", "Economía", "USD corrientes"),
    "NY.GDP.MKTP.KD.ZG": ("pib_crecimiento_pct", "Economía", "% anual"),
    "NV.AGR.TOTL.ZS":    ("agricultura_pct_pib", "Economía", "% del PIB"),
    "NV.IND.TOTL.ZS":    ("industria_pct_pib", "Economía", "% del PIB"),
    "NV.SRV.TOTL.ZS":    ("servicios_pct_pib", "Economía", "% del PIB"),
    "NE.EXP.GNFS.CD":    ("exportaciones_usd", "Economía", "USD corrientes"),
    "NE.IMP.GNFS.CD":    ("importaciones_usd", "Economía", "USD corrientes"),
    "NE.EXP.GNFS.ZS":    ("exportaciones_pct_pib", "Economía", "% del PIB"),
    "NE.IMP.GNFS.ZS":    ("importaciones_pct_pib", "Economía", "% del PIB"),
    "BX.TRF.PWKR.DT.GD.ZS": ("remesas_pct_pib", "Economía", "% del PIB"),
    "FP.CPI.TOTL.ZG":    ("inflacion_pct", "Economía", "% anual"),
    # Demografia
    "SP.POP.TOTL":       ("poblacion_total", "Demografía", "habitantes"),
    "SP.URB.TOTL.IN.ZS": ("poblacion_urbana_pct", "Demografía", "% población"),
    "SP.RUR.TOTL.ZS":    ("poblacion_rural_pct", "Demografía", "% población"),
    "SP.POP.GROW":       ("crecimiento_poblacion_pct", "Demografía", "% anual"),
    "SP.DYN.TFRT.IN":    ("fecundidad_hijos_por_mujer", "Demografía", "hijos por mujer"),
    "SP.DYN.LE00.IN":    ("esperanza_vida_anios", "Demografía", "años"),
    # Educacion
    "SE.ADT.LITR.ZS":    ("alfabetizacion_adultos_pct", "Educación", "% 15+ años"),
    "SE.PRM.NENR":       ("matricula_neta_primaria_pct", "Educación", "%"),
    "SE.SEC.NENR":       ("matricula_neta_secundaria_pct", "Educación", "%"),
    "SE.TER.ENRR":       ("matricula_bruta_terciaria_pct", "Educación", "%"),
    "SE.XPD.TOTL.GD.ZS": ("gasto_educacion_pct_pib", "Educación", "% del PIB"),
    # Infraestructura
    "EG.ELC.ACCS.ZS":    ("electricidad_total_pct", "Infraestructura", "% población"),
    "EG.ELC.ACCS.UR.ZS": ("electricidad_urbana_pct", "Infraestructura", "% población urbana"),
    "EG.ELC.ACCS.RU.ZS": ("electricidad_rural_pct", "Infraestructura", "% población rural"),
    "IT.NET.USER.ZS":    ("internet_usuarios_pct", "Infraestructura", "% población"),
    "IT.CEL.SETS.P2":    ("lineas_moviles_por_100", "Infraestructura", "por 100 hab."),
    "IT.NET.BBND.P2":    ("banda_ancha_fija_por_100", "Infraestructura", "por 100 hab."),
    # Salud
    "SH.XPD.CHEX.GD.ZS": ("gasto_salud_total_pct_pib", "Salud", "% del PIB"),
    "SH.XPD.GHED.GD.ZS": ("gasto_salud_publico_pct_pib", "Salud", "% del PIB"),
    "SH.XPD.OOPC.CH.ZS": ("gasto_bolsillo_pct_gasto_salud", "Salud", "% gasto salud"),
    "SH.MED.PHYS.ZS":    ("medicos_por_1000_hab", "Salud", "por 1,000 hab."),
    "SH.MED.BEDS.ZS":    ("camas_hospital_por_1000_hab", "Salud", "por 1,000 hab."),
    "SP.DYN.IMRT.IN":    ("mortalidad_infantil_por_1000", "Salud", "por 1,000 nacidos vivos"),
}

# IDH (PNUD): prefijo de columna -> (nombre, unidad)
IDH_COLS = {
    "hdi":   ("idh", "índice 0-1"),
    "le":    ("idh_esperanza_vida", "años"),
    "eys":   ("idh_anios_esperados_escolaridad", "años"),
    "mys":   ("idh_anios_promedio_escolaridad", "años"),
    "gnipc": ("idh_ingreso_per_capita_ppa", "USD PPA 2021"),
}


def leer_banco_mundial():
    """Lee el CSV de datos que viene dentro de cada ZIP del Banco Mundial."""
    filas, catalogo = [], {}
    zips = list(ENTRADA.glob("*.zip"))
    sueltos = [p for p in ENTRADA.glob("API_*.csv")]  # por si ya descomprimiste
    if not zips and not sueltos:
        sys.exit("No encontre los ZIP del Banco Mundial en la carpeta 'descargas'.")
    fuentes = []
    for z in zips:
        with zipfile.ZipFile(z) as zf:
            for n in zf.namelist():
                if n.startswith("API_") and n.endswith(".csv"):
                    fuentes.append((n, zf.read(n)))
    for p in sueltos:
        fuentes.append((p.name, p.read_bytes()))

    for nombre, contenido in fuentes:
        texto = contenido.decode("utf-8-sig", errors="replace")
        # Las primeras 4 lineas son metadatos ("Data Source","Last Updated Date"...); el encabezado real empieza en "Country Name"
        lineas = texto.splitlines()
        inicio = next(i for i, l in enumerate(lineas) if l.startswith('"Country Name"') or l.startswith('"País"') or l.startswith('"Country'))
        df = pd.read_csv(io.StringIO("\n".join(lineas[inicio:])))
        df = df.loc[:, ~df.columns.str.startswith("Unnamed")]
        df.columns = ["pais_nombre", "iso3", "indicador_nombre", "codigo"] + list(df.columns[4:])
        df = df[df.iso3.isin(PAISES)]
        for _, r in df[["codigo", "indicador_nombre"]].drop_duplicates().iterrows():
            catalogo[r.codigo] = r.indicador_nombre
        if not TODOS:
            df = df[df.codigo.isin(INDICADORES)]
        largo = df.melt(id_vars=["pais_nombre", "iso3", "indicador_nombre", "codigo"],
                        var_name="anio", value_name="valor").dropna(subset=["valor"])
        largo["anio"] = largo["anio"].astype(int)
        filas.append(largo)
        print(f"  Banco Mundial: {nombre} -> {largo.codigo.nunique()} indicadores, {len(largo)} datos")

    bm = pd.concat(filas, ignore_index=True)
    bm["indicador"] = bm.codigo.map(lambda c: INDICADORES.get(c, (c,))[0])
    bm["categoria"] = bm.codigo.map(lambda c: INDICADORES.get(c, (None, "Otros"))[1])
    bm["unidad"] = bm.codigo.map(lambda c: INDICADORES.get(c, (None, None, ""))[2])
    bm["fuente"] = "Banco Mundial WDI"
    return bm, catalogo


def leer_idh():
    archivos = list(ENTRADA.glob("HDR*Composite_indices_complete_time_series*.csv"))
    if not archivos:
        print("  (No encontre el CSV del IDH; se omite)")
        return pd.DataFrame()
    try:
        df = pd.read_csv(archivos[0], encoding="utf-8")
    except UnicodeDecodeError:
        df = pd.read_csv(archivos[0], encoding="latin-1")
    df = df[df.iso3.isin(PAISES)]
    filas = []
    for col in df.columns:
        m = re.fullmatch(r"([a-z]+)_(\d{4})", col)
        if m and m.group(1) in IDH_COLS:
            pref, anio = m.group(1), int(m.group(2))
            nombre, unidad = IDH_COLS[pref]
            for _, r in df.iterrows():
                if pd.notna(r[col]):
                    filas.append({"iso3": r.iso3, "anio": anio, "codigo": f"HDR.{pref}",
                                  "indicador": nombre, "categoria": "Desarrollo humano",
                                  "unidad": unidad, "valor": float(r[col]), "fuente": "PNUD HDR 2025"})
    idh = pd.DataFrame(filas)
    print(f"  IDH (PNUD): {len(idh)} datos, años {idh.anio.min()}-{idh.anio.max()}")
    return idh


def leer_departamentos():
    archivos = list(ENTRADA.glob("hnd_admpop_adm1*.csv"))
    if not archivos:
        print("  (No encontre el CSV de departamentos de HDX; se omite)")
        return
    df = pd.read_csv(archivos[0])
    df = df[~df.iloc[:, 0].astype(str).str.startswith("#")]  # quita la fila de etiquetas HXL
    cols = {c.upper(): c for c in df.columns}
    nombre = cols.get("ADM1_ES") or cols.get("ADM1_NAME") or [c for c in df.columns if "ADM1" in c.upper() and "PCODE" not in c.upper()][0]
    pcode = cols.get("ADM1_PCODE")
    total = cols.get("T_TL") or [c for c in df.columns if c.upper().startswith("T_")][0]
    out = pd.DataFrame({
        "fecha": "2024-01-01",
        "codigo_departamento": df[pcode] if pcode else "",
        "departamento": df[nombre],
        "poblacion": pd.to_numeric(df[total], errors="coerce"),
    })
    for c_orig, c_new in (("F_TL", "mujeres"), ("M_TL", "hombres")):
        if c_orig in cols:
            out[c_new] = pd.to_numeric(df[cols[c_orig]], errors="coerce")
    out["pct_nacional"] = (100 * out.poblacion / out.poblacion.sum()).round(2)
    out = out.sort_values("poblacion", ascending=False)
    out.to_csv(SALIDA / "poblacion_departamentos_hnd.csv", index=False, encoding="utf-8")
    print(f"  Departamentos (HDX): {len(out)} departamentos")


def main():
    print("Leyendo archivos de", ENTRADA)
    bm, catalogo = leer_banco_mundial()
    idh = leer_idh()
    leer_departamentos()

    datos = pd.concat([bm, idh], ignore_index=True)
    datos = datos[(datos.anio >= ANIO_MIN) & (datos.anio <= ANIO_MAX)]
    datos["pais"] = datos.iso3.map(PAISES)
    # Balanza comercial (derivada) tambien en el formato largo
    w = datos.pivot_table(index=["iso3", "anio"], columns="indicador", values="valor")
    if {"exportaciones_usd", "importaciones_usd"} <= set(w.columns):
        bal = (w.exportaciones_usd - w.importaciones_usd).dropna().rename("valor").reset_index()
        bal = bal.assign(codigo="calc.balanza", indicador="balanza_comercial_usd", categoria="Economía",
                         unidad="USD corrientes", fuente="Cálculo: exportaciones - importaciones (BM WDI)")
        extra = [bal]
        if "pib_usd" in w.columns:
            pct = (100 * (w.exportaciones_usd - w.importaciones_usd) / w.pib_usd).dropna().rename("valor").reset_index()
            extra.append(pct.assign(codigo="calc.balanza_pct", indicador="balanza_comercial_pct_pib",
                                    categoria="Economía", unidad="% del PIB",
                                    fuente="Cálculo: (X - M) / PIB (BM WDI)"))
        datos = pd.concat([datos] + extra, ignore_index=True)
        datos["pais"] = datos.iso3.map(PAISES)
    datos["fecha"] = datos.anio.astype(str) + "-01-01"   # Grafana necesita una columna de tiempo
    largo = datos[["fecha", "anio", "iso3", "pais", "categoria", "indicador", "unidad", "valor", "fuente", "codigo"]] \
        .sort_values(["indicador", "iso3", "anio"])
    largo.to_csv(SALIDA / "grafana_hnd_esp_largo.csv", index=False, encoding="utf-8", float_format="%.6g")

    ancho = largo.pivot_table(index=["fecha", "anio", "iso3", "pais"], columns="indicador", values="valor").reset_index()
    ancho.columns.name = None
    ancho.sort_values(["iso3", "anio"]).to_csv(SALIDA / "grafana_hnd_esp_ancho.csv", index=False,
                                               encoding="utf-8", float_format="%.6g")

    cat = [{"codigo": c, "indicador": v[0], "categoria": v[1], "unidad": v[2],
            "descripcion_original": catalogo.get(c, "")} for c, v in INDICADORES.items()]
    cat += [{"codigo": f"HDR.{k}", "indicador": v[0], "categoria": "Desarrollo humano", "unidad": v[1],
             "descripcion_original": "PNUD HDR 2025"} for k, v in IDH_COLS.items()]
    pd.DataFrame(cat).to_csv(SALIDA / "catalogo_indicadores.csv", index=False, encoding="utf-8")

    print(f"\nListo -> {SALIDA}")
    print(f"  grafana_hnd_esp_largo.csv: {len(largo)} filas, {largo.indicador.nunique()} indicadores")
    print(f"  grafana_hnd_esp_ancho.csv: {len(ancho)} filas (2 paises x {ancho.anio.nunique()} años)")
    faltan = [v[0] for v in INDICADORES.values() if v[0] not in set(largo.indicador)]
    if faltan:
        print("  Sin datos en los archivos para:", ", ".join(faltan))


if __name__ == "__main__":
    main()
