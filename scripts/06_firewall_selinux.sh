#!/usr/bin/env bash
# ---------------------------------------------------------------
# 06_firewall_selinux.sh : Abre el puerto de Grafana y mantiene SELinux en enforcing
# (esqueleto de la Fase 1: la logica se implementa en su fase)
# ---------------------------------------------------------------
set -Eeuo pipefail
# shellcheck source=lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
activar_trap

log "06_firewall_selinux.sh: pendiente de implementar"