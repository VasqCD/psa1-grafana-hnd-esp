-- ---------------------------------------------------------------
-- 03_vistas.sql : vistas que consume Grafana (con el usuario grafana_ro).
-- CREATE OR REPLACE VIEW: idempotente. El SELECT sobre la BD completa
-- ya se otorga a grafana_ro en 01_mysql.sh, asi que cubre tambien estas vistas.
-- ---------------------------------------------------------------

-- Serie larga: una fila por pais, indicador y año, con todos los textos legibles
CREATE OR REPLACE VIEW v_series AS
SELECT v.fecha, v.anio, p.nombre AS pais, p.iso3, i.nombre AS indicador, i.titulo,
       i.unidad, c.nombre AS categoria, i.termino_informe, v.valor
FROM valor_indicador v
JOIN pais p      ON p.iso3 = v.pais_iso3
JOIN indicador i ON i.id   = v.indicador_id
JOIN categoria c ON c.id   = i.categoria_id;

-- Ultimo año con dato por pais e indicador
CREATE OR REPLACE VIEW v_ultimo_valor AS
SELECT s.* FROM v_series s
JOIN (SELECT iso3, indicador, MAX(anio) AS anio FROM v_series GROUP BY iso3, indicador) u
  ON u.iso3 = s.iso3 AND u.indicador = s.indicador AND u.anio = s.anio;

-- Composicion del PIB por sector (para barras apiladas)
CREATE OR REPLACE VIEW v_composicion_pib AS
SELECT anio, pais,
  MAX(CASE WHEN indicador = 'agricultura_pct_pib' THEN valor END) AS agricultura,
  MAX(CASE WHEN indicador = 'industria_pct_pib'   THEN valor END) AS industria,
  MAX(CASE WHEN indicador = 'servicios_pct_pib'   THEN valor END) AS servicios
FROM v_series GROUP BY anio, pais;
