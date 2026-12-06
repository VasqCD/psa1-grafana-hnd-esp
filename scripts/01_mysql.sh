#!/usr/bin/env bash
# ---------------------------------------------------------------
# 01_mysql.sh : Instala MySQL, crea BD y usuarios, activa local_infile
# (esqueleto de la Fase 1: la logica se implementa en su fase)
# ---------------------------------------------------------------
set -Eeuo pipefail
# shellcheck source=lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
activar_trap

log "01_mysql.sh: pendiente de implementar"