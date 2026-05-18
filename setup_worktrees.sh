#!/usr/bin/env bash
set -euo pipefail
IFS=$'\n\t'

# Configurações padrão (podem ser sobrescritas por variáveis de ambiente)
WORKTREES_ROOT="${WORKTREES_ROOT:-/media/mateus/Servidor/projetos/pessoal/worktrees}"
FINAL_ROOT="${FINAL_ROOT:-/media/mateus/Servidor/projetos/pessoal/oraculo-budget}"
AGENTS="${AGENTS:-kratos athena hades hefesto zeus}"
PROJECT_NAME="${PROJECT_NAME:-oraculo-budget}"

if [ -z "$WORKTREES_ROOT" ] || [ -z "$FINAL_ROOT" ]; then
  echo "ERRO: WORKTREES_ROOT e FINAL_ROOT devem estar definidas" >&2
  echo "Ex.: export WORKTREES_ROOT=/path/to/worktrees" >&2
  echo "Ex.: export FINAL_ROOT=/path/to/final/repo" >&2
  exit 1
fi

# Detect START_POINT (para a branch de origem)
START_POINT="origin/main"
if git -C "$FINAL_ROOT" ls-remote --heads origin main >/dev/null 2>&1; then
  START_POINT="origin/main"
elif git -C "$FINAL_ROOT" ls-remote --heads origin master >/dev/null 2>&1; then
  START_POINT="origin/master"
fi
echo "[setup_worktrees] START_POINT=$START_POINT"

mkdir -p "$WORKTREES_ROOT"

# Parse AGENTS array
IFS=' ' read -r -a AGENTS_ARRAY <<< "$AGENTS"

for AGENT in "${AGENTS_ARRAY[@]}"; do
  BRANCH="agent-${AGENT}"
  WORKTREE_PATH="$WORKTREES_ROOT/$AGENT"

  if [ -d "$WORKTREE_PATH" ]; then
    echo "[${AGENT}] Worktree já existe: $WORKTREE_PATH (branch $BRANCH)"
    continue
  fi

  if git -C "$FINAL_ROOT" rev-parse --verify --quiet "$BRANCH"; then
    echo "[${AGENT}] - Branch $BRANCH já existe. Adicionando worktree."
    git -C "$FINAL_ROOT" worktree add "$WORKTREE_PATH" "$BRANCH" || {
      echo "Erro ao adicionar worktree para $AGENT"; exit 1; }
  else
    echo "[${AGENT}] - Criando nova branch $BRANCH a partir de $START_POINT"
    git -C "$FINAL_ROOT" fetch origin "$START_POINT" >/dev/null 2>&1 || true
    git -C "$FINAL_ROOT" worktree add -b "$BRANCH" "$WORKTREE_PATH" "$START_POINT" || {
      echo "Erro ao criar worktree para $AGENT"; exit 1; }
  fi
  echo "[${AGENT}] Worktree criado: $WORKTREE_PATH (branch $BRANCH)"
done

echo "Setup de worktrees concluído. Verifique: $WORKTREES_ROOT"

# FIM
