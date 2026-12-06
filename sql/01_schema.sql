-- ---------------------------------------------------------------
-- 01_schema.sql : modelo relacional normalizado + tablas staging.
-- Idempotente: todo es CREATE TABLE IF NOT EXISTS.
-- Se ejecuta como psa1_etl sobre la BD socioeconomico (04_cargar_mysql.sh).
-- ---------------------------------------------------------------

-- ===== Tablas normalizadas =====

CREATE TABLE IF NOT EXISTS pais (
  iso3   CHAR(3)     PRIMARY KEY,
  nombre VARCHAR(60) NOT NULL
);

CREATE TABLE IF NOT EXISTS categoria (
  id     TINYINT UNSIGNED AUTO_INCREMENT PRIMARY KEY,
  nombre VARCHAR(40) NOT NULL UNIQUE      -- Economia, Demografia, Educacion, Infraestructura, Salud, Desarrollo humano
);

CREATE TABLE IF NOT EXISTS fuente (
  id     TINYINT UNSIGNED AUTO_INCREMENT PRIMARY KEY,
  nombre VARCHAR(120) NOT NULL UNIQUE,
  url    VARCHAR(255)
);

CREATE TABLE IF NOT EXISTS indicador (
  id              SMALLINT UNSIGNED AUTO_INCREMENT PRIMARY KEY,
  codigo          VARCHAR(40)  NOT NULL UNIQUE,   -- NY.GDP.MKTP.CD, HDR.hdi, calc.balanza...
  nombre          VARCHAR(80)  NOT NULL UNIQUE,   -- pib_usd, idh...
  titulo          VARCHAR(120) NOT NULL,          -- "PIB (USD corrientes)", se muestra en Grafana
  descripcion     VARCHAR(255),
  unidad          VARCHAR(40),
  termino_informe VARCHAR(60),                    -- uno de los 8 terminos del informe (NULL si es complementario)
  categoria_id    TINYINT UNSIGNED NOT NULL,
  fuente_id       TINYINT UNSIGNED NOT NULL,
  FOREIGN KEY (categoria_id) REFERENCES categoria(id),
  FOREIGN KEY (fuente_id)    REFERENCES fuente(id)
);

CREATE TABLE IF NOT EXISTS valor_indicador (
  pais_iso3    CHAR(3)           NOT NULL,
  indicador_id SMALLINT UNSIGNED NOT NULL,
  anio         SMALLINT          NOT NULL,
  fecha        DATE              NOT NULL,        -- anio-01-01, columna de tiempo para Grafana
  valor        DOUBLE            NOT NULL,
  PRIMARY KEY (pais_iso3, indicador_id, anio),
  INDEX idx_ind_fecha (indicador_id, fecha),
  FOREIGN KEY (pais_iso3)    REFERENCES pais(iso3),
  FOREIGN KEY (indicador_id) REFERENCES indicador(id)
);

CREATE TABLE IF NOT EXISTS departamento (
  codigo    VARCHAR(8)  PRIMARY KEY,              -- HN01...HN18
  nombre    VARCHAR(60) NOT NULL,
  pais_iso3 CHAR(3)     NOT NULL DEFAULT 'HND',
  FOREIGN KEY (pais_iso3) REFERENCES pais(iso3)
);

CREATE TABLE IF NOT EXISTS poblacion_departamento (
  departamento_codigo VARCHAR(8) NOT NULL,
  anio       SMALLINT     NOT NULL,
  poblacion  INT UNSIGNED NOT NULL,
  mujeres    INT UNSIGNED,
  hombres    INT UNSIGNED,
  PRIMARY KEY (departamento_codigo, anio),
  FOREIGN KEY (departamento_codigo) REFERENCES departamento(codigo)
);

-- ===== Staging: espejo exacto de los CSV, todo como texto =====
-- Con LOAD DATA LOCAL el servidor descarta o recorta en silencio los valores que no
-- caben en el tipo de la columna. Por eso el staging es VARCHAR: nada se rechaza al
-- cargar y la conversion de tipos ocurre (y se puede auditar) en 02_carga.sql.
-- Se vacian con TRUNCATE en cada carga.

CREATE TABLE IF NOT EXISTS stg_largo (
  fecha     VARCHAR(10),
  anio      VARCHAR(6),
  iso3      VARCHAR(8),
  pais      VARCHAR(60),
  categoria VARCHAR(40),
  indicador VARCHAR(80),
  unidad    VARCHAR(40),
  valor     VARCHAR(40),
  fuente    VARCHAR(120),
  codigo    VARCHAR(40)
);

CREATE TABLE IF NOT EXISTS stg_departamentos (
  fecha               VARCHAR(10),
  codigo_departamento VARCHAR(8),
  departamento        VARCHAR(60),
  poblacion           VARCHAR(20),
  mujeres             VARCHAR(20),
  hombres             VARCHAR(20),
  pct_nacional        VARCHAR(20)
);

CREATE TABLE IF NOT EXISTS stg_catalogo (
  codigo               VARCHAR(40),
  indicador            VARCHAR(80),
  categoria            VARCHAR(40),
  unidad               VARCHAR(40),
  descripcion_original VARCHAR(255)
);
