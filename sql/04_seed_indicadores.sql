-- ---------------------------------------------------------------
-- 04_seed_indicadores.sql : titulo legible, descripcion corta y termino del
-- informe de los 42 indicadores (tabla de la seccion 7 de PLANTEAMIENTO.md) y url de
-- las fuentes. Se ejecuta DESPUES de 02_carga.sql (los indicadores ya existen).
-- Idempotente: es un UPDATE sobre filas existentes.
-- termino_informe NULL = indicador complementario (fuera de los 8 terminos).
-- ---------------------------------------------------------------

DROP TEMPORARY TABLE IF EXISTS tmp_seed_indicador;
CREATE TEMPORARY TABLE tmp_seed_indicador (
  nombre          VARCHAR(80)  NOT NULL PRIMARY KEY,
  titulo          VARCHAR(120) NOT NULL,
  descripcion     VARCHAR(255) NOT NULL,
  termino_informe VARCHAR(60)
) DEFAULT CHARSET = utf8mb4;

INSERT INTO tmp_seed_indicador (nombre, titulo, descripcion, termino_informe) VALUES
-- Economia
('pib_usd', 'PIB (USD corrientes)', 'Valor de todos los bienes y servicios finales producidos en el país en el año, en dólares corrientes.', 'PIB'),
('pib_per_capita_usd', 'PIB per cápita (USD corrientes)', 'PIB dividido entre la población a mitad de año, en dólares corrientes.', 'PIB'),
('pib_crecimiento_pct', 'Crecimiento del PIB (% anual)', 'Variación porcentual anual del PIB a precios constantes.', 'PIB'),
('agricultura_pct_pib', 'Agricultura (% del PIB)', 'Valor agregado de agricultura, ganadería, silvicultura y pesca como porcentaje del PIB.', 'Composición del PIB'),
('industria_pct_pib', 'Industria (% del PIB)', 'Valor agregado de minería, manufactura, construcción y servicios públicos como porcentaje del PIB.', 'Composición del PIB'),
('servicios_pct_pib', 'Servicios (% del PIB)', 'Valor agregado del sector servicios (comercio, transporte, finanzas, administración) como porcentaje del PIB.', 'Composición del PIB'),
('exportaciones_usd', 'Exportaciones de bienes y servicios (USD corrientes)', 'Valor de los bienes y servicios vendidos al resto del mundo, en dólares corrientes.', 'Balanza comercial'),
('importaciones_usd', 'Importaciones de bienes y servicios (USD corrientes)', 'Valor de los bienes y servicios comprados al resto del mundo, en dólares corrientes.', 'Balanza comercial'),
('exportaciones_pct_pib', 'Exportaciones de bienes y servicios (% del PIB)', 'Exportaciones de bienes y servicios como porcentaje del PIB.', 'Balanza comercial'),
('importaciones_pct_pib', 'Importaciones de bienes y servicios (% del PIB)', 'Importaciones de bienes y servicios como porcentaje del PIB.', 'Balanza comercial'),
('balanza_comercial_usd', 'Balanza comercial (USD corrientes)', 'Exportaciones menos importaciones de bienes y servicios. Positiva es superávit, negativa es déficit. Indicador calculado.', 'Balanza comercial'),
('balanza_comercial_pct_pib', 'Balanza comercial (% del PIB)', 'Exportaciones menos importaciones, dividido entre el PIB. Indicador calculado.', 'Balanza comercial'),
('remesas_pct_pib', 'Remesas recibidas (% del PIB)', 'Transferencias de trabajadores migrantes recibidas, como porcentaje del PIB.', NULL),
('inflacion_pct', 'Inflación, precios al consumidor (% anual)', 'Variación porcentual anual del índice de precios al consumidor.', NULL),
-- Demografia
('poblacion_total', 'Población total', 'Número de habitantes a mitad de año, sin distinguir situación legal o ciudadanía.', 'Población'),
('poblacion_urbana_pct', 'Población urbana (% del total)', 'Porcentaje de la población que vive en áreas urbanas.', 'Población'),
('poblacion_rural_pct', 'Población rural (% del total)', 'Porcentaje de la población que vive en áreas rurales.', 'Población'),
('crecimiento_poblacion_pct', 'Crecimiento de la población (% anual)', 'Variación porcentual anual de la población total.', 'Población'),
('fecundidad_hijos_por_mujer', 'Tasa de fecundidad (hijos por mujer)', 'Número de hijos que tendría una mujer si viviera hasta el fin de su edad fértil con las tasas actuales.', NULL),
('esperanza_vida_anios', 'Esperanza de vida al nacer (años)', 'Años que viviría un recién nacido si se mantienen los patrones de mortalidad actuales.', 'Cobertura de salud'),
-- Educacion
('alfabetizacion_adultos_pct', 'Alfabetización de adultos (% de 15 años o más)', 'Porcentaje de personas de 15 años o más que saben leer y escribir.', NULL),
('matricula_neta_primaria_pct', 'Matrícula neta en primaria (%)', 'Niños en edad escolar de primaria matriculados en ese nivel, como porcentaje de su grupo de edad.', NULL),
('matricula_neta_secundaria_pct', 'Matrícula neta en secundaria (%)', 'Jóvenes en edad escolar de secundaria matriculados en ese nivel, como porcentaje de su grupo de edad.', NULL),
('matricula_bruta_terciaria_pct', 'Matrícula bruta en educación terciaria (%)', 'Matrícula total en educación superior como porcentaje de la población del grupo de edad posterior a secundaria.', NULL),
('gasto_educacion_pct_pib', 'Gasto en educación (% del PIB)', 'Gasto público total en educación como porcentaje del PIB.', NULL),
-- Infraestructura
('electricidad_total_pct', 'Acceso a electricidad (% de la población)', 'Porcentaje de la población total con acceso a electricidad.', 'Energía eléctrica'),
('electricidad_urbana_pct', 'Acceso a electricidad, zona urbana (% de la población urbana)', 'Porcentaje de la población urbana con acceso a electricidad.', 'Energía eléctrica'),
('electricidad_rural_pct', 'Acceso a electricidad, zona rural (% de la población rural)', 'Porcentaje de la población rural con acceso a electricidad.', 'Energía eléctrica'),
('internet_usuarios_pct', 'Usuarios de internet (% de la población)', 'Porcentaje de personas que usaron internet en los últimos tres meses.', 'Penetración de internet'),
('lineas_moviles_por_100', 'Suscripciones a telefonía móvil (por cada 100 personas)', 'Suscripciones a telefonía móvil de pospago y prepago activas, por cada 100 habitantes.', 'Penetración de internet'),
('banda_ancha_fija_por_100', 'Suscripciones a banda ancha fija (por cada 100 personas)', 'Suscripciones a internet de banda ancha fija, por cada 100 habitantes.', 'Penetración de internet'),
-- Salud
('gasto_salud_total_pct_pib', 'Gasto corriente en salud (% del PIB)', 'Gasto total en salud (público y privado) como porcentaje del PIB.', 'Cobertura de salud'),
('gasto_salud_publico_pct_pib', 'Gasto público en salud (% del PIB)', 'Gasto del gobierno en salud como porcentaje del PIB.', 'Cobertura de salud'),
('gasto_bolsillo_pct_gasto_salud', 'Gasto de bolsillo en salud (% del gasto en salud)', 'Parte del gasto en salud que pagan directamente los hogares, como porcentaje del gasto total en salud.', 'Cobertura de salud'),
('medicos_por_1000_hab', 'Médicos (por cada 1.000 habitantes)', 'Número de médicos, incluidos generalistas y especialistas, por cada 1.000 habitantes.', 'Cobertura de salud'),
('camas_hospital_por_1000_hab', 'Camas de hospital (por cada 1.000 habitantes)', 'Camas de hospitales públicos, privados y especializados, por cada 1.000 habitantes.', 'Cobertura de salud'),
('mortalidad_infantil_por_1000', 'Mortalidad infantil (por cada 1.000 nacidos vivos)', 'Muertes de menores de un año por cada 1.000 nacidos vivos.', 'Cobertura de salud'),
-- Desarrollo humano
('idh', 'Índice de Desarrollo Humano (IDH)', 'Índice compuesto de salud, educación e ingreso, de 0 a 1. Más cerca de 1 es mayor desarrollo humano.', 'IDH'),
('idh_esperanza_vida', 'IDH: esperanza de vida al nacer (años)', 'Componente de salud del IDH: años que viviría un recién nacido con los patrones de mortalidad actuales.', 'IDH'),
('idh_anios_esperados_escolaridad', 'IDH: años esperados de escolaridad', 'Componente de educación del IDH: años de escolaridad que un niño en edad de ingresar a la escuela puede esperar recibir.', 'IDH'),
('idh_anios_promedio_escolaridad', 'IDH: años promedio de escolaridad', 'Componente de educación del IDH: años promedio de escolaridad de la población de 25 años o más.', 'IDH'),
('idh_ingreso_per_capita_ppa', 'IDH: ingreso nacional bruto per cápita (USD PPA 2021)', 'Componente de ingreso del IDH: ingreso nacional bruto por persona, en dólares de paridad de poder adquisitivo de 2021.', 'IDH');

-- Aplica el seed a la tabla real
UPDATE indicador i
JOIN tmp_seed_indicador s ON s.nombre = i.nombre
SET i.titulo = s.titulo,
    i.descripcion = s.descripcion,
    i.termino_informe = s.termino_informe;

DROP TEMPORARY TABLE tmp_seed_indicador;

-- URL de las fuentes (los nombres salen de la columna fuente del CSV).
-- Los indicadores calculados (Calculo: ...) se derivan de datos del Banco Mundial.
UPDATE fuente SET url = 'https://datatopics.worldbank.org/world-development-indicators/'
WHERE nombre LIKE 'Banco Mundial%' OR nombre LIKE '%(BM WDI)%';
UPDATE fuente SET url = 'https://hdr.undp.org/data-center/documentation-and-downloads'
WHERE nombre LIKE 'PNUD%';
