# Fundamentos Socioeconómicos: Honduras vs España (Grafana + MySQL)

Proyecto integrador de *Programación para Sistemas Abiertos I* (UTH).
Integrantes: Christian Nolberto Vásquez Dubón y Helmer Canales.

Laboratorio que se instala con un solo script en **Rocky Linux** y deja funcionando:

- **MySQL 8.4** con un modelo relacional normalizado (países, categorías, fuentes, indicadores, valores, departamentos).
- **Grafana** con el datasource y el dashboard ya aprovisionados, sin pasos manuales.
- Un dashboard con **los 42 indicadores** de Honduras y España (1980 a 2025) y la **población por departamento** de Honduras.

Repositorio: <https://github.com/VasqCD/psa1-grafana-hnd-esp>

## Instalación

En una VM Rocky Linux (probado en 10.3) con acceso a internet:

```bash
git clone https://github.com/VasqCD/psa1-grafana-hnd-esp.git
cd psa1-grafana-hnd-esp
sudo ./install.sh
```

Tarda unos 5 minutos. Al terminar imprime las direcciones de acceso y la clave del administrador:

```
Instalación terminada: MySQL y Grafana desplegados.
  Ver el dashboard (sin clave, solo lectura):
      http://<IP>:3000/d/psa1-hnd-esp
  Panel de administración de Grafana (con clave):
      http://<IP>:3000/login
  Usuario   : admin
  Clave     : (generada durante la instalación)
```

Las claves de MySQL y de Grafana se generan en cada instalación y quedan en `/root/.psa1_credenciales` (solo root). Nunca se suben al repositorio.

### Opciones de `install.sh`

| Opción | Efecto |
|---|---|
| `--sin-descarga` | No descarga las fuentes: usa los CSV de `data/respaldo/` |
| `--paso N` | Corre solo el paso N (0 a 7), útil para la demo |
| `--con-mqtt` | Reservada para un paso opcional (Node-RED + MQTT), aún no incluido |

Pasos: 0 prerrequisitos, 1 MySQL, 2 descarga, 3 ETL, 4 carga en MySQL, 5 Grafana, 6 firewall y SELinux, 7 verificación.

### Desinstalar

```bash
sudo ./uninstall.sh --si --paquetes
```

Borra la base de datos, los datos descargados, la configuración de Grafana y los paquetes de MySQL y Grafana. Sin `--paquetes` conserva los paquetes. Sin `--si` pide confirmación.

## Configuración

Todo lo configurable está en `config.env` (rutas, puertos, nombre de la BD, URLs de descarga). Por defecto el dashboard se puede ver sin clave en modo solo lectura; para desactivarlo, poner `GRAFANA_ACCESO_ANONIMO="no"`. El panel de administración siempre pide usuario y clave.

## Dashboard

| Resumen, departamentos y composición del PIB | Evolución del IDH y economía |
|---|---|
| ![Resumen](docs/img/01_resumen_y_departamentos.png) | ![IDH y economía](docs/img/02_idh_y_economia.png) |

Capturas del resto de las filas (demografía, educación, infraestructura, salud, desarrollo humano y explorador) en `docs/img/`.

## Fuentes de datos

- Banco Mundial, *World Development Indicators*: Honduras y España.
- PNUD, Informe de Desarrollo Humano 2025 (IDH).
- HDX (OCHA): población por departamento de Honduras, 2024.

## Estructura

```
install.sh / uninstall.sh   punto de entrada y reversa
config.env                  variables de configuración
scripts/                    pasos 00 a 07 y lib.sh (funciones comunes)
etl/                        unificar_datos.py (ETL) y generar_dashboard.py
sql/                        esquema, carga, vistas y seed de indicadores
grafana/                    aprovisionamiento y dashboard generado
data/respaldo/              CSV limpios de respaldo si una descarga falla
docs/                       manuales en LaTeX y capturas
```

## Documentación

- Manual técnico: `docs/MANUAL_TECNICO.tex`
- Manual de usuario: `docs/MANUAL_USUARIO.tex`
- Planteamiento original del proyecto: `PLANTEAMIENTO.md`

## Notas sobre los datos

Estas ausencias vienen de las fuentes y no son errores:

- España no tiene composición del PIB antes de 1995 en el Banco Mundial.
- La electricidad de España es 100 % en toda la serie.
- Algunos indicadores de educación casi no tienen datos para España.
- El IDH empieza en 1990 y el gasto en salud en 2000.
