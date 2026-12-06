-- ---------------------------------------------------------------
-- 02_carga.sql : staging -> tablas normalizadas.
-- Idempotente: correrlo N veces deja exactamente las mismas filas.
--  * pais, departamento, valor_indicador, poblacion_departamento (llave natural):
--    INSERT ... SELECT ... ON DUPLICATE KEY UPDATE.
--  * categoria, fuente, indicador (llave AUTO_INCREMENT): se insertan solo las
--    filas que faltan (NOT EXISTS) para no gastar ids en cada corrida
--    (un TINYINT se agotaria tras unas decenas de recargas).
-- Se ejecuta como psa1_etl; el staging ya viene cargado por 04_cargar_mysql.sh.
-- ---------------------------------------------------------------

-- ===== pais =====
INSERT INTO pais (iso3, nombre)
SELECT * FROM (
  SELECT iso3, MAX(pais) AS nombre FROM stg_largo WHERE iso3 <> '' GROUP BY iso3
) AS n
ON DUPLICATE KEY UPDATE nombre = n.nombre;

-- ===== categoria =====
INSERT INTO categoria (nombre)
SELECT DISTINCT s.categoria FROM stg_largo s
WHERE s.categoria <> ''
  AND NOT EXISTS (SELECT 1 FROM categoria c WHERE c.nombre = s.categoria);

-- ===== fuente (la url se completa en 04_seed_indicadores.sql) =====
INSERT INTO fuente (nombre)
SELECT DISTINCT s.fuente FROM stg_largo s
WHERE s.fuente <> ''
  AND NOT EXISTS (SELECT 1 FROM fuente f WHERE f.nombre = s.fuente);

-- ===== indicador =====
-- Una fila por indicador del CSV largo. El titulo legible, la descripcion corta y el
-- termino del informe los fija 04_seed_indicadores.sql; aqui el titulo arranca igual
-- al nombre y la descripcion con la original del catalogo (si existe).
-- Primero se insertan los nuevos...
INSERT INTO indicador (codigo, nombre, titulo, descripcion, unidad, categoria_id, fuente_id)
SELECT d.codigo, d.indicador, d.indicador, cat.descripcion_original, d.unidad, c.id, f.id
FROM (
  SELECT indicador, MAX(codigo) AS codigo, MAX(unidad) AS unidad,
         MAX(categoria) AS categoria, MAX(fuente) AS fuente
  FROM stg_largo WHERE indicador <> '' GROUP BY indicador
) d
JOIN categoria c ON c.nombre = d.categoria
JOIN fuente    f ON f.nombre = d.fuente
LEFT JOIN (
  SELECT indicador, MAX(descripcion_original) AS descripcion_original
  FROM stg_catalogo GROUP BY indicador
) cat ON cat.indicador = d.indicador
WHERE NOT EXISTS (SELECT 1 FROM indicador i WHERE i.nombre = d.indicador);

-- ...y luego se refrescan los datos estructurales de los que ya existian.
UPDATE indicador i
JOIN (
  SELECT indicador, MAX(codigo) AS codigo, MAX(unidad) AS unidad,
         MAX(categoria) AS categoria, MAX(fuente) AS fuente
  FROM stg_largo WHERE indicador <> '' GROUP BY indicador
) d ON d.indicador = i.nombre
JOIN categoria c ON c.nombre = d.categoria
JOIN fuente    f ON f.nombre = d.fuente
SET i.codigo = d.codigo, i.unidad = d.unidad,
    i.categoria_id = c.id, i.fuente_id = f.id;

-- ===== valor_indicador =====
-- CAST explicito: en modo estricto un valor no numerico o una fecha invalida
-- aborta la carga en lugar de perderse.
INSERT INTO valor_indicador (pais_iso3, indicador_id, anio, fecha, valor)
SELECT * FROM (
  SELECT s.iso3                      AS pais_iso3,
         i.id                        AS indicador_id,
         CAST(s.anio AS SIGNED)      AS anio,
         CAST(s.fecha AS DATE)       AS fecha,
         CAST(s.valor AS DOUBLE)     AS valor
  FROM stg_largo s
  JOIN indicador i ON i.nombre = s.indicador
  WHERE s.valor IS NOT NULL AND s.valor <> ''
) AS n
ON DUPLICATE KEY UPDATE fecha = n.fecha, valor = n.valor;

-- Si una recarga trae menos filas que la anterior, se eliminan las que ya no estan
-- en el CSV (la tabla queda como espejo exacto de la ultima carga).
DELETE v FROM valor_indicador v
WHERE NOT EXISTS (
  SELECT 1 FROM stg_largo s
  JOIN indicador i ON i.nombre = s.indicador
  WHERE s.iso3 = v.pais_iso3 AND i.id = v.indicador_id
    AND CAST(s.anio AS SIGNED) = v.anio
    AND s.valor IS NOT NULL AND s.valor <> ''
);

-- ===== departamento =====
INSERT INTO departamento (codigo, nombre, pais_iso3)
SELECT * FROM (
  SELECT codigo_departamento AS codigo, departamento AS nombre, 'HND' AS pais_iso3
  FROM stg_departamentos WHERE codigo_departamento <> ''
) AS n
ON DUPLICATE KEY UPDATE nombre = n.nombre, pais_iso3 = n.pais_iso3;

-- ===== poblacion_departamento =====
INSERT INTO poblacion_departamento (departamento_codigo, anio, poblacion, mujeres, hombres)
SELECT * FROM (
  SELECT codigo_departamento                    AS departamento_codigo,
         YEAR(CAST(fecha AS DATE))              AS anio,
         CAST(poblacion AS UNSIGNED)            AS poblacion,
         CAST(NULLIF(mujeres, '') AS UNSIGNED)  AS mujeres,
         CAST(NULLIF(hombres, '') AS UNSIGNED)  AS hombres
  FROM stg_departamentos WHERE codigo_departamento <> ''
) AS n
ON DUPLICATE KEY UPDATE poblacion = n.poblacion, mujeres = n.mujeres, hombres = n.hombres;
