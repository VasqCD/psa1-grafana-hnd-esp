#!/usr/bin/env bash
# ---------------------------------------------------------------
# 00_prerequisitos.sh : Verifica Rocky, actualiza lo minimo e instala paquetes base
# (esqueleto de la Fase 1: la logica se implementa en su fase)
# ---------------------------------------------------------------
set -Eeuo pipefail
# shellcheck source=lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
activar_trap

log "00_prerequisitos.sh: pendiente de implementar"