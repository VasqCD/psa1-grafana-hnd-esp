# Fundamentos socioeconomicos: Honduras vs Espana (Grafana + MySQL)

Proyecto integrador de Programacion para Sistemas Abiertos I (UTH).
Integrantes: Christian Nolberto Vasquez Dubon y Helmer Canales.

Instalacion automatizada en Rocky Linux de un laboratorio con MySQL (modelo relacional) y Grafana con un dashboard que muestra los 42 indicadores y la poblacion por departamento de Honduras.

## Instalacion

```bash
git clone https://github.com/<usuario>/psa1-grafana-hnd-esp.git
cd psa1-grafana-hnd-esp
sudo ./install.sh
```

Al final se imprime la URL (`http://<IP>:3000`), el usuario y la clave de Grafana.

Opciones: `--sin-descarga` (usa `data/respaldo/`), `--paso N` (solo un paso, 0 a 7), `--con-mqtt` (opcional).
Para desinstalar: `sudo ./uninstall.sh`.

## Fuentes de datos

- Banco Mundial (World Development Indicators): Honduras y Espana.
- PNUD, Informe de Desarrollo Humano 2025 (IDH).
- HDX (OCHA): poblacion por departamento de Honduras, 2024.

## Estado

En construccion. Ver `PLANTEAMIENTO.md` para las fases y decisiones.