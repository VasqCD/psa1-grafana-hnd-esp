# Proyecto Grafana PSA1: Honduras vs España
## Instrucciones para el agente que construye el laboratorio

> Guarda este archivo como `PLANTEAMIENTO.md` en la raíz del repositorio para que quede como contexto permanente.
> Trabajas sobre una VM **Rocky Linux** (ya instalada) por **SSH** y tienes **GitHub** conectado.

---

## 1. Contexto

Proyecto integrador de *Programación para Sistemas Abiertos I* (UTH). Integrantes: Christian Nolberto Vásquez Dubón y Helmer Canales.

Ya existe:
- Un informe (sección 3) con 8 términos: **PIB, composición del PIB, balanza comercial, IDH, población por departamento, cobertura de energía eléctrica, cobertura de salud, penetración de internet**. Países: **Honduras (HND) y España (ESP)**, 1980-2025.
- Un ETL en Python ya probado: `etl/unificar_datos.py` (viene en este kit). Lee las descargas oficiales y genera:
  - `grafana_hnd_esp_largo.csv`: formato largo, **42 indicadores, ~3,110 filas**. Columnas: `fecha,anio,iso3,pais,categoria,indicador,unidad,valor,fuente,codigo`
  - `grafana_hnd_esp_ancho.csv`: 92 filas (2 países × 46 años), una columna por indicador
  - `poblacion_departamentos_hnd.csv`: 18 departamentos. Columnas: `fecha,codigo_departamento,departamento,poblacion,mujeres,hombres,pct_nacional`
  - `catalogo_indicadores.csv`: columnas `codigo,indicador,categoria,unidad,descripcion_original`
- Corrida real del ETL en la máquina del usuario:
  ```
  Banco Mundial: API_ESP_... -> 35 indicadores, 1613 datos
  Banco Mundial: API_HND_... -> 35 indicadores, 1659 datos
  IDH (PNUD): 340 datos, años 1990-2023
  Departamentos (HDX): 18 departamentos
  grafana_hnd_esp_largo.csv: 3110 filas, 42 indicadores
  ```

## 2. Qué se evalúa (requisitos del docente)

1. **Bash scripting**: la aplicación debe ser **instalable con un script automatizado**.
2. El script:
   - **descarga** las bases de datos de las fuentes oficiales;
   - **descarga e instala Grafana**;
   - **instala MySQL** (base de datos relacional; es obligatorio) y la **alimenta** con los datos (CSV/Excel);
   - deja Grafana **configurado y con el dashboard listo**, sin pasos manuales.
3. El dashboard debe **mostrar TODOS los indicadores, sin omitir ninguno** (los 42 más la población por departamento).
4. Se entrega vía **repositorio de GitHub** que se clona e instala.
5. Opcional, permitido por el docente: Node-RED con MQTT o SNMP. **No es requisito.** Hazlo solo al final, si todo lo demás funciona (fase 9).

Entregables de la Tarea 7 (los hacen los integrantes, tú ayudas con los manuales): manual técnico, manual de usuario, presentación PowerPoint y video de al menos 10 minutos explicando **todos** los indicadores con el dashboard.

## 3. Arquitectura

```
Fuentes oficiales (Banco Mundial, PNUD, HDX)
        │  curl (02_descargar_datos.sh)
        ▼
/opt/psa1/descargas/  (ZIP + CSV crudos)
        │  python3 etl/unificar_datos.py (03_etl.sh)
        ▼
/opt/psa1/salida/*.csv  (limpios, formato largo)
        │  LOAD DATA LOCAL INFILE → tablas staging → INSERT…SELECT normalizado (04_cargar_mysql.sh)
        ▼
MySQL 8: BD `socioeconomico` (modelo relacional + vistas)
        │  datasource MySQL aprovisionado (usuario de solo lectura)
        ▼
Grafana (puerto 3000): dashboard aprovisionado desde JSON
```

## 4. Estructura del repositorio

Nombre sugerido: `psa1-grafana-hnd-esp`

```
psa1-grafana-hnd-esp/
├── PLANTEAMIENTO.md                     # este archivo
├── README.md                     # instalación en una línea, capturas, créditos y fuentes
├── install.sh                    # punto de entrada único: sudo ./install.sh
├── uninstall.sh                  # revierte todo (para probar instalación limpia)
├── config.env                    # variables: rutas, puertos, nombre de BD, URLs de descarga
├── scripts/
│   ├── lib.sh                    # funciones comunes: log, error, check_root, spinner, colores
│   ├── 00_prerequisitos.sh       # verifica Rocky, dnf update mínimo, paquetes base
│   ├── 01_mysql.sh               # instala MySQL, crea BD, usuarios, local_infile
│   ├── 02_descargar_datos.sh     # descarga las fuentes (con reintentos y respaldo)
│   ├── 03_etl.sh                 # prepara Python + pandas y corre el ETL
│   ├── 04_cargar_mysql.sh        # crea esquema y carga datos
│   ├── 05_grafana.sh             # instala Grafana, aprovisiona datasource y dashboard
│   ├── 06_firewall_selinux.sh    # abre el 3000/tcp y deja SELinux en enforcing
│   └── 07_verificar.sh           # pruebas automáticas de que todo quedó bien
├── etl/
│   ├── unificar_datos.py         # (del kit; solo se ajustan rutas por argumento)
│   └── generar_dashboard.py      # genera el JSON del dashboard desde la tabla `indicador`
├── sql/
│   ├── 01_schema.sql             # tablas normalizadas + staging
│   ├── 02_carga.sql              # staging → tablas finales
│   └── 03_vistas.sql             # vistas para Grafana
├── grafana/
│   ├── provisioning/datasources/mysql.yaml
│   ├── provisioning/dashboards/psa1.yaml
│   └── dashboards/hnd_esp.json   # generado por generar_dashboard.py (también se versiona)
├── data/respaldo/                # copia de los CSV limpios (si una descarga falla)
└── docs/
    ├── MANUAL_TECNICO.md
    └── MANUAL_USUARIO.md
```

Instalación final esperada, la que verá el docente:
```bash
git clone https://github.com/<usuario>/psa1-grafana-hnd-esp.git
cd psa1-grafana-hnd-esp
sudo ./install.sh
# → al final imprime: URL http://<IP>:3000, usuario/clave y resumen de filas cargadas
```

## 5. Reglas para los scripts bash (es lo que se califica)

- `#!/usr/bin/env bash` + `set -Eeuo pipefail` + `trap` que muestre en qué paso falló.
- **Idempotentes**: correr `install.sh` dos veces no rompe nada ni duplica datos (usa `IF NOT EXISTS`, `TRUNCATE` del staging, `INSERT … ON DUPLICATE KEY UPDATE`, y revisa si un paquete ya está instalado).
- Verifica que corre como root y en Rocky Linux (`/etc/os-release`, `ID=rocky`); si no, sale con un mensaje claro.
- Log completo en `/var/log/psa1-install.log` y mensajes cortos con color en pantalla: `[1/7] Instalando MySQL… OK`.
- Todo lo configurable va en `config.env`: nada de rutas ni URLs fijas dentro de los scripts.
- La contraseña de MySQL se **genera** con `openssl rand` y se guarda en `/root/.psa1_credenciales` (permisos 600). Nunca se sube al repo.
- `install.sh` solo orquesta: hace `source` de `config.env` y `lib.sh` y llama los pasos en orden. Acepta flags `--sin-descarga` (usa `data/respaldo/`) y `--paso N` (correr solo un paso), útiles para la demo.
- Comentarios en español explicando cada bloque: el código se va a explicar en el video y en el manual técnico.
- Pasa `shellcheck` sin errores.

## 6. Fases de trabajo (en orden, con criterio de "listo")

Haz commit al terminar cada fase. Prueba en la VM, no solo escribas.

### Fase 0: Reconocimiento de la VM
- `cat /etc/os-release`, versión de Rocky (8 o 9), RAM, disco, IP, acceso a internet (`curl -I https://api.worldbank.org`), estado de SELinux y firewalld.
- Revisa si ya hay MySQL/MariaDB o Grafana instalados (pueden chocar con lo nuevo).
- **Listo cuando:** anotaste versión, IP y conflictos en `docs/MANUAL_TECNICO.md` (sección "Entorno").

### Fase 1: Repo y esqueleto
- Crea el repo en GitHub con la estructura de la sección 4, `lib.sh`, `config.env` y un `install.sh` que ya recorra los pasos (aunque estén vacíos).
- `.gitignore`: `descargas/`, `salida/`, credenciales, `*.log`.
- **Listo cuando:** `sudo ./install.sh` corre de principio a fin mostrando los 7 pasos.

### Fase 2: MySQL (`01_mysql.sh`)
- Paquete `mysql-server` desde AppStream: **no MariaDB**, el requisito dice MySQL. Verifica el nombre exacto del paquete en tu versión de Rocky con `dnf info mysql-server`.
- `systemctl enable --now mysqld`.
- Habilita `local_infile=1` en un archivo de `/etc/my.cnf.d/psa1.cnf` y reinicia el servicio. Sin esto no funciona `LOAD DATA LOCAL INFILE`.
- Crea la BD `socioeconomico` (utf8mb4) y dos usuarios:
  - `psa1_etl`: todos los privilegios sobre `socioeconomico`, para cargar;
  - `grafana_ro`: **solo SELECT**, para Grafana (buena práctica que se puede explicar en el video).
- **Listo cuando:** `mysql -u grafana_ro -p -e "SHOW DATABASES"` muestra `socioeconomico`.

### Fase 3: Descarga de datos (`02_descargar_datos.sh`)
URLs (ponlas en `config.env`):

| Archivo destino | URL |
|---|---|
| `WB_HND.zip` | `https://api.worldbank.org/v2/en/country/HND?downloadformat=csv` |
| `WB_ESP.zip` | `https://api.worldbank.org/v2/en/country/ESP?downloadformat=csv` |
| `HDR25_Composite_indices_complete_time_series.csv` | `https://hdr.undp.org/sites/default/files/2025_HDR/HDR25_Composite_indices_complete_time_series.csv` |
| `hnd_admpop_adm1_2024.csv` | `https://data.humdata.org/dataset/6203b8df-ef66-4e55-baba-6d8547438a77/resource/6fb7fbab-b923-46b2-9645-152051371b7b/download/hnd_admpop_adm1_2024.csv` |

- `curl -fL --retry 3 --retry-delay 5 -o …`, y después de bajar valida: tamaño mínimo (los ZIP pesan más de 100 KB) y que el ZIP abra (`unzip -t`).
- Si una descarga falla, avisa y usa la copia de `data/respaldo/`. **El script nunca se queda a medias.**
- Imprime una tabla: archivo, tamaño, OK/RESPALDO.
- **Listo cuando:** los 4 archivos quedan en `/opt/psa1/descargas/` y validados.

### Fase 4: ETL (`03_etl.sh`)
- Necesita Python 3 y pandas. En Rocky 9 el `python3` del sistema es 3.9; pandas 3.x pide una versión más nueva. Opciones, en orden de preferencia:
  1. crear un **venv** en `/opt/psa1/venv` y `pip install "pandas<3"`, que funciona con 3.9;
  2. o instalar `python3.11` desde AppStream y hacer el venv con esa versión.
- Adapta `unificar_datos.py` para recibir `--entrada` y `--salida` por argumento (hoy usa carpetas relativas al script). **No cambies la lógica**: ya está probada con datos reales.
- Copia los CSV resultantes a `data/respaldo/` y súbelos al repo (son pequeños, menos de 1 MB).
- **Listo cuando:** `salida/grafana_hnd_esp_largo.csv` tiene ~3,110 filas y 42 indicadores distintos, y `poblacion_departamentos_hnd.csv` tiene 18 filas.

### Fase 5: Modelo relacional y carga (`sql/*.sql`, `04_cargar_mysql.sh`)
El docente pide una BD **relacional**, así que **no** se carga el CSV como una sola tabla plana: se **normaliza**. Esquema mínimo:

```sql
-- 01_schema.sql
CREATE TABLE IF NOT EXISTS pais (
  iso3   CHAR(3)     PRIMARY KEY,
  nombre VARCHAR(60) NOT NULL
);
CREATE TABLE IF NOT EXISTS categoria (
  id     TINYINT UNSIGNED AUTO_INCREMENT PRIMARY KEY,
  nombre VARCHAR(40) NOT NULL UNIQUE           -- Economía, Demografía, Educación, Infraestructura, Salud, Desarrollo humano
);
CREATE TABLE IF NOT EXISTS fuente (
  id     TINYINT UNSIGNED AUTO_INCREMENT PRIMARY KEY,
  nombre VARCHAR(120) NOT NULL UNIQUE,
  url    VARCHAR(255)
);
CREATE TABLE IF NOT EXISTS indicador (
  id           SMALLINT UNSIGNED AUTO_INCREMENT PRIMARY KEY,
  codigo       VARCHAR(40)  NOT NULL UNIQUE,   -- NY.GDP.MKTP.CD, HDR.hdi, calc.balanza…
  nombre       VARCHAR(80)  NOT NULL UNIQUE,   -- pib_usd, idh…
  titulo       VARCHAR(120) NOT NULL,          -- "PIB (USD corrientes)" para mostrar en Grafana
  descripcion  VARCHAR(255),
  unidad       VARCHAR(40),
  termino_informe VARCHAR(60),                 -- cuál de los 8 términos de la sección 3 cubre (o NULL si es complementario)
  categoria_id TINYINT UNSIGNED NOT NULL,
  fuente_id    TINYINT UNSIGNED NOT NULL,
  FOREIGN KEY (categoria_id) REFERENCES categoria(id),
  FOREIGN KEY (fuente_id)    REFERENCES fuente(id)
);
CREATE TABLE IF NOT EXISTS valor_indicador (
  pais_iso3    CHAR(3)           NOT NULL,
  indicador_id SMALLINT UNSIGNED NOT NULL,
  anio         SMALLINT          NOT NULL,
  fecha        DATE              NOT NULL,      -- anio-01-01, la columna de tiempo para Grafana
  valor        DOUBLE            NOT NULL,
  PRIMARY KEY (pais_iso3, indicador_id, anio),
  INDEX idx_ind_fecha (indicador_id, fecha),
  FOREIGN KEY (pais_iso3)    REFERENCES pais(iso3),
  FOREIGN KEY (indicador_id) REFERENCES indicador(id)
);
CREATE TABLE IF NOT EXISTS departamento (
  codigo    VARCHAR(8)  PRIMARY KEY,           -- HN01…HN18
  nombre    VARCHAR(60) NOT NULL,
  pais_iso3 CHAR(3)     NOT NULL DEFAULT 'HND',
  FOREIGN KEY (pais_iso3) REFERENCES pais(iso3)
);
CREATE TABLE IF NOT EXISTS poblacion_departamento (
  departamento_codigo VARCHAR(8) NOT NULL,
  anio       SMALLINT NOT NULL,
  poblacion  INT UNSIGNED NOT NULL,
  mujeres    INT UNSIGNED,
  hombres    INT UNSIGNED,
  PRIMARY KEY (departamento_codigo, anio),
  FOREIGN KEY (departamento_codigo) REFERENCES departamento(codigo)
);
-- Staging: espejo exacto de los CSV (se vacían en cada carga)
CREATE TABLE IF NOT EXISTS stg_largo (...);          -- mismas 10 columnas del CSV largo
CREATE TABLE IF NOT EXISTS stg_departamentos (...);  -- mismas columnas del CSV de departamentos
CREATE TABLE IF NOT EXISTS stg_catalogo (...);       -- mismas columnas de catalogo_indicadores.csv
```

Carga en `04_cargar_mysql.sh`:
1. `TRUNCATE` del staging, luego `LOAD DATA LOCAL INFILE '…csv' INTO TABLE stg_… FIELDS TERMINATED BY ',' OPTIONALLY ENCLOSED BY '"' IGNORE 1 LINES` con `mysql --local-infile=1`. Ojo: hay valores con coma dentro de comillas (la columna `fuente`) y acentos, así que usa `CHARACTER SET utf8mb4`.
2. `02_carga.sql`: `INSERT … SELECT DISTINCT … ON DUPLICATE KEY UPDATE` hacia `pais`, `categoria`, `fuente`, `indicador`, `valor_indicador`, `departamento`, `poblacion_departamento`.
3. El `titulo` legible de cada indicador (por ejemplo `pib_usd` → "PIB (USD corrientes)") y el `termino_informe` se llenan con un `UPDATE` o un seed SQL a partir de la tabla de la sección 7.

Vistas para Grafana (`03_vistas.sql`):
```sql
CREATE OR REPLACE VIEW v_series AS
SELECT v.fecha, v.anio, p.nombre AS pais, p.iso3, i.nombre AS indicador, i.titulo,
       i.unidad, c.nombre AS categoria, i.termino_informe, v.valor
FROM valor_indicador v
JOIN pais p      ON p.iso3 = v.pais_iso3
JOIN indicador i ON i.id   = v.indicador_id
JOIN categoria c ON c.id   = i.categoria_id;

CREATE OR REPLACE VIEW v_ultimo_valor AS   -- último año con dato por país e indicador
SELECT s.* FROM v_series s
JOIN (SELECT iso3, indicador, MAX(anio) anio FROM v_series GROUP BY iso3, indicador) u
  ON u.iso3 = s.iso3 AND u.indicador = s.indicador AND u.anio = s.anio;

CREATE OR REPLACE VIEW v_composicion_pib AS  -- para barras apiladas
SELECT anio, pais,
  MAX(CASE WHEN indicador='agricultura_pct_pib' THEN valor END) AS agricultura,
  MAX(CASE WHEN indicador='industria_pct_pib'   THEN valor END) AS industria,
  MAX(CASE WHEN indicador='servicios_pct_pib'   THEN valor END) AS servicios
FROM v_series GROUP BY anio, pais;
```
Otorga `SELECT` sobre las tablas y vistas a `grafana_ro`.

- **Listo cuando:**
  ```sql
  SELECT COUNT(*) FROM valor_indicador;                         -- ≈ 3110
  SELECT COUNT(*) FROM indicador;                               -- 42
  SELECT COUNT(DISTINCT pais_iso3) FROM valor_indicador;        -- 2
  SELECT COUNT(*) FROM poblacion_departamento;                  -- 18
  SELECT * FROM v_series WHERE indicador='idh' AND anio=2023;   -- HND 0.645, ESP 0.918
  ```
  Y correr la carga dos veces deja los mismos conteos (idempotente).

### Fase 6: Grafana (`05_grafana.sh`)
- Instala desde el **repositorio oficial RPM de Grafana** (`rpm.grafana.com`), con su llave GPG y un archivo `.repo` en `/etc/yum.repos.d/`. **Verifica la configuración actual del repo en la documentación oficial de Grafana antes de escribirla**; no la escribas de memoria.
- `systemctl enable --now grafana-server`.
- Clave de admin: genera una, aplícala con el CLI de Grafana (`grafana cli admin reset-admin-password …`; confirma la sintaxis de tu versión) y guárdala en `/root/.psa1_credenciales`.
- **Aprovisionamiento automático, sin clics:**
  - `grafana/provisioning/datasources/mysql.yaml` → `/etc/grafana/provisioning/datasources/`. Tipo `mysql`, host `localhost:3306`, BD `socioeconomico`, usuario `grafana_ro`, `uid: psa1-mysql`. La clave se inyecta al copiar el archivo (con `envsubst` o `sed`), nunca se versiona.
  - `grafana/provisioning/dashboards/psa1.yaml` apunta a `/var/lib/grafana/dashboards/psa1/`, donde se copia `hnd_esp.json`.
  - Ajusta el dueño a `grafana:grafana` y revisa el contexto de SELinux (`restorecon -Rv`).
- Firewall (`06_firewall_selinux.sh`): `firewall-cmd --permanent --add-port=3000/tcp && firewall-cmd --reload`. SELinux se queda en enforcing, no lo desactives. Si algo bloquea, documenta el boolean o contexto que hiciste falta.
- **Listo cuando:** `curl -s localhost:3000/api/health` responde `ok`, y por API (`/api/datasources`, `/api/search?query=Honduras`) aparecen el datasource y el dashboard.

### Fase 7: Dashboard: TODOS los indicadores (`generar_dashboard.py`)
No armes 42 paneles a mano: **genera el JSON con un script** que lee la tabla `indicador` (o el `catalogo_indicadores.csv`) y crea un panel por indicador. Así es imposible omitir uno, y el generador se puede explicar en el manual técnico.

Configuración del dashboard:
- Título: **"Fundamentos Socioeconómicos: Honduras vs España"**, `uid: psa1-hnd-esp`.
- Rango de tiempo fijo: `1980-01-01` a `2025-12-31`. Zona horaria `utc`; si no, los años salen corridos un día.
- Colores fijos por país en todos los paneles: Honduras azul, España rojo (*field override* por nombre de serie).
- Variable `$indicador` (consulta: `SELECT nombre FROM indicador`) para un panel "Explorador".
- Consulta tipo de una serie, en formato *Time series*; la columna `metric` separa las líneas por país:
  ```sql
  SELECT fecha AS time, pais AS metric, valor AS value
  FROM v_series
  WHERE indicador = 'idh' AND $__timeFilter(fecha)
  ORDER BY fecha
  ```
- Un panel con datos de un solo país es correcto: muestra lo que hay. No lo ocultes.

Estructura, una *row* por bloque y en este orden:

| # | Row | Paneles |
|---|---|---|
| 0 | **Resumen** | *Stat* del último valor de HND y ESP para: PIB, PIB per cápita, IDH, población, internet, electricidad. Una tabla con `v_ultimo_valor` (los 42 indicadores, ambos países y el año del dato). |
| 1 | **Panel obligatorio 1: Población por departamento** | Bar chart horizontal de los 18 departamentos (ordenado de mayor a menor) y un *Pie chart* o tabla con el % nacional. Si queda tiempo, un mapa (*Geomap*). |
| 2 | **Panel obligatorio 2: Composición del PIB** | Barras apiladas por año (agricultura/industria/servicios) para HND y otras para ESP, desde `v_composicion_pib`. |
| 3 | **Panel obligatorio 3: Evolución del IDH** | Serie de tiempo del IDH HND vs ESP (1990-2023) más sus 4 componentes. |
| 4 | Economía | Un panel por indicador de esa categoría (14, incluida la balanza) |
| 5 | Demografía | uno por indicador (6) |
| 6 | Educación | uno por indicador (5) |
| 7 | Infraestructura | uno por indicador (6) |
| 8 | Salud | uno por indicador (6) |
| 9 | Desarrollo humano | uno por indicador (5) |
| 10 | Explorador | Serie de tiempo con `$indicador` |

Cada panel lleva: título legible (columna `titulo`), unidad en el eje (en Grafana, `currencyUSD` para USD, `percent` para %, `short` para el resto), y en la **descripción** del panel la definición corta y la fuente. Eso aparece en el ícono ⓘ y sirve para el video.

- **Listo cuando:** `07_verificar.sh` confirma por la API de Grafana que el dashboard tiene **al menos un panel por cada uno de los 42 indicadores** (compara los nombres en el JSON contra `SELECT nombre FROM indicador`) y el panel de departamentos. Abre el dashboard, toma capturas de pantalla y guárdalas en `docs/img/`.

### Fase 8: Verificación (`07_verificar.sh`) y prueba limpia
- Revisa servicios activos (`mysqld`, `grafana-server`), puerto 3000 abierto, conteos de la fase 5, salud de Grafana, datasource OK (`/api/datasources/uid/psa1-mysql/health`) y la cobertura de los 42 indicadores en el dashboard.
- Imprime un resumen final: ✔/✘ por cada check, la URL y dónde están las credenciales.
- **Prueba de fuego:** `sudo ./uninstall.sh` y luego `sudo ./install.sh` desde un clon nuevo del repo. Tiene que quedar todo funcionando sin tocar nada a mano. Si puedes, pruébalo también en un snapshot limpio de la VM.

### Fase 9 (opcional): Node-RED + MQTT
Solo si las fases 0-8 están completas y probadas. Idea simple que suma puntos: Mosquitto (broker MQTT) + Node-RED, con un flujo que lee `v_ultimo_valor` de MySQL y publica cada indicador en un tópico `psa1/<pais>/<indicador>`. Va en un script aparte, `scripts/08_nodered_mqtt.sh`, que `install.sh` corre solo con el flag `--con-mqtt`. Grafana se queda leyendo MySQL; no compliques el flujo principal.

### Fase 10: Manuales (borradores en `docs/`)
- **MANUAL_TECNICO.md:** requisitos de la VM, arquitectura (diagrama de la sección 3), estructura del repo, qué hace cada script paso a paso, modelo entidad-relación (tablas, llaves y vistas), aprovisionamiento de Grafana, cómo actualizar los datos (volver a correr los pasos 2 a 4), solución de problemas (local_infile, SELinux, firewall, versión de Python) y cómo desinstalar.
- **MANUAL_USUARIO.md:** cómo entrar a Grafana, recorrido por cada fila del dashboard con capturas, cómo cambiar el rango de tiempo, usar el Explorador, ver la definición de un indicador (ícono ⓘ) y exportar un panel.
- Los integrantes los pasan luego a Word/PDF. La presentación y el video los hacen ellos.

## 7. Los 42 indicadores (ninguno puede faltar en el dashboard)

| Categoría | Indicador (`nombre`) | Código fuente | Término del informe |
|---|---|---|---|
| Economía | pib_usd | NY.GDP.MKTP.CD | PIB |
| Economía | pib_per_capita_usd | NY.GDP.PCAP.CD | PIB |
| Economía | pib_crecimiento_pct | NY.GDP.MKTP.KD.ZG | PIB |
| Economía | agricultura_pct_pib | NV.AGR.TOTL.ZS | Composición del PIB |
| Economía | industria_pct_pib | NV.IND.TOTL.ZS | Composición del PIB |
| Economía | servicios_pct_pib | NV.SRV.TOTL.ZS | Composición del PIB |
| Economía | exportaciones_usd | NE.EXP.GNFS.CD | Balanza comercial |
| Economía | importaciones_usd | NE.IMP.GNFS.CD | Balanza comercial |
| Economía | exportaciones_pct_pib | NE.EXP.GNFS.ZS | Balanza comercial |
| Economía | importaciones_pct_pib | NE.IMP.GNFS.ZS | Balanza comercial |
| Economía | balanza_comercial_usd | calc.balanza | Balanza comercial |
| Economía | balanza_comercial_pct_pib | calc.balanza_pct | Balanza comercial |
| Economía | remesas_pct_pib | BX.TRF.PWKR.DT.GD.ZS | complementario |
| Economía | inflacion_pct | FP.CPI.TOTL.ZG | complementario |
| Demografía | poblacion_total | SP.POP.TOTL | Población |
| Demografía | poblacion_urbana_pct | SP.URB.TOTL.IN.ZS | Población |
| Demografía | poblacion_rural_pct | SP.RUR.TOTL.ZS | Población |
| Demografía | crecimiento_poblacion_pct | SP.POP.GROW | Población |
| Demografía | fecundidad_hijos_por_mujer | SP.DYN.TFRT.IN | complementario |
| Demografía | esperanza_vida_anios | SP.DYN.LE00.IN | Cobertura de salud |
| Educación | alfabetizacion_adultos_pct | SE.ADT.LITR.ZS | complementario |
| Educación | matricula_neta_primaria_pct | SE.PRM.NENR | complementario |
| Educación | matricula_neta_secundaria_pct | SE.SEC.NENR | complementario |
| Educación | matricula_bruta_terciaria_pct | SE.TER.ENRR | complementario |
| Educación | gasto_educacion_pct_pib | SE.XPD.TOTL.GD.ZS | complementario |
| Infraestructura | electricidad_total_pct | EG.ELC.ACCS.ZS | Energía eléctrica |
| Infraestructura | electricidad_urbana_pct | EG.ELC.ACCS.UR.ZS | Energía eléctrica |
| Infraestructura | electricidad_rural_pct | EG.ELC.ACCS.RU.ZS | Energía eléctrica |
| Infraestructura | internet_usuarios_pct | IT.NET.USER.ZS | Penetración de internet |
| Infraestructura | lineas_moviles_por_100 | IT.CEL.SETS.P2 | Penetración de internet |
| Infraestructura | banda_ancha_fija_por_100 | IT.NET.BBND.P2 | Penetración de internet |
| Salud | gasto_salud_total_pct_pib | SH.XPD.CHEX.GD.ZS | Cobertura de salud |
| Salud | gasto_salud_publico_pct_pib | SH.XPD.GHED.GD.ZS | Cobertura de salud |
| Salud | gasto_bolsillo_pct_gasto_salud | SH.XPD.OOPC.CH.ZS | Cobertura de salud |
| Salud | medicos_por_1000_hab | SH.MED.PHYS.ZS | Cobertura de salud |
| Salud | camas_hospital_por_1000_hab | SH.MED.BEDS.ZS | Cobertura de salud |
| Salud | mortalidad_infantil_por_1000 | SP.DYN.IMRT.IN | Cobertura de salud |
| Desarrollo humano | idh | HDR.hdi | IDH |
| Desarrollo humano | idh_esperanza_vida | HDR.le | IDH |
| Desarrollo humano | idh_anios_esperados_escolaridad | HDR.eys | IDH |
| Desarrollo humano | idh_anios_promedio_escolaridad | HDR.mys | IDH |
| Desarrollo humano | idh_ingreso_per_capita_ppa | HDR.gnipc | IDH |

Además, fuera de esta tabla: **población por departamento de Honduras** (18 departamentos, tabla `poblacion_departamento`). Es el octavo término del informe y el panel obligatorio 1.

Cosas que **no son errores** (documéntalas, no las "arregles"):
- España no tiene composición del PIB antes de 1995 en el Banco Mundial.
- La electricidad de España es 100 % plana en toda la serie.
- Algunos indicadores de educación (por ejemplo la alfabetización) casi no tienen datos para España.
- El IDH empieza en 1990 (el PNUD no lo calcula antes).
- El gasto en salud empieza en 2000.

## 8. Restricciones

- **No** uses MariaDB, SQLite ni el plugin CSV de Grafana como fuente principal: el requisito es MySQL relacional.
- **No** desactives SELinux ni firewalld.
- **No** subas credenciales, `descargas/` ni logs al repo.
- **No** cambies la lógica del ETL; solo agrega argumentos de rutas.
- Para la configuración de Grafana (repo RPM, CLI de admin, formato del aprovisionamiento, JSON del dashboard) y de MySQL 8 (`local_infile`, sintaxis de `LOAD DATA`), **consulta la documentación oficial vigente** antes de escribirla, y **prueba en la VM** cada script antes de hacer commit.
- Antes de cualquier acción destructiva en la VM (borrar BD, desinstalar paquetes que ya existían), pregunta al usuario.

## 9. Definición de terminado

- [ ] `git clone … && sudo ./install.sh` en una VM Rocky limpia deja todo funcionando sin pasos manuales.
- [ ] MySQL con el modelo relacional cargado: 42 indicadores, 2 países, ~3,110 valores, 18 departamentos.
- [ ] Grafana en `http://<IP>:3000` con el datasource y el dashboard aprovisionados.
- [ ] Los 42 indicadores y la población por departamento visibles, incluidos los 3 paneles obligatorios.
- [ ] `07_verificar.sh` en verde.
- [ ] `uninstall.sh` funciona y reinstalar funciona.
- [ ] README, MANUAL_TECNICO y MANUAL_USUARIO en `docs/`, con capturas.
- [ ] (Opcional) Node-RED + MQTT con `--con-mqtt`.

## 10. Decisiones del equipo (prevalecen sobre lo anterior si hay conflicto)

- Base de datos: **MySQL** confirmado (no Postgres).
- VM real: **Rocky Linux 10.3**, Python 3.12 de sistema, 2 CPU, 3.5 GB RAM. Verificar paquetes y repos en Rocky 10, no asumir 8 o 9.
- Los manuales se escriben en **LaTeX**: `docs/MANUAL_TECNICO.tex` y `docs/MANUAL_USUARIO.tex` (en lugar de .md).
- `install.sh` muestra 8 pasos (scripts 00 a 07), formato `[n/8]`.
- `--sin-descarga` omite los pasos 2 y 3 y carga los CSV limpios de `data/respaldo/`.
- La VM es local y desechable (VMware): sin restricciones extra de seguridad para el usuario de SSH, pero las claves de MySQL y Grafana se siguen generando y nunca se versionan.
- Flujo de trabajo: editar en Windows, sincronizar a la VM, probar ahi, commit al terminar cada fase. El usuario sube la carpeta a GitHub.
- Roles de subagentes: modelo mas capaz revisa, modelo medio implementa y prueba, modelo mas pequeno redacta documentacion.
