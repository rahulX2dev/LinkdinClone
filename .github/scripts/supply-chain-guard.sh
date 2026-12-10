#!/usr/bin/env bash
# Supply-chain guard.
# Fails when patterns used by the PolinRider / Contagious Interview campaign show up in tracked files:
#   - VS Code tasks that run automatically when a folder is opened
#   - obfuscated extensionless droppers (e.g. "init", ".vscode/ing")
#   - JavaScript payloads hidden behind whitespace at the end of config files
#   - blockchain-hosted payload loaders
#   - package.json scripts that run "node init"
#   - committed secrets in .env files
# Run locally:  bash .github/scripts/supply-chain-guard.sh
# Use as hook:  ln -s ../../.github/scripts/supply-chain-guard.sh .git/hooks/pre-commit
set -u
cd "$(git rev-parse --show-toplevel)" || exit 2
fail=0
bad() { echo "::error::$1"; fail=1; }
SELF=':!.github/scripts/supply-chain-guard.sh'

# 1. VS Code auto-run tasks / automatic task permission
if hits=$(git grep -nIE 'folderOpen|allowAutomaticTasks"[[:space:]]*:[[:space:]]*true' -- ':(glob)**/.vscode/**' ':(glob).vscode/**' 2>/dev/null) && [ -n "$hits" ]; then
  echo "$hits"; bad "VS Code auto-run task found (runOn folderOpen / allowAutomaticTasks)"
fi

# 2. obfuscated extensionless droppers
while IFS= read -r -d '' f; do
  base=${f##*/}
  case "$base" in *.*) [[ "$f" == .vscode/* || "$f" == */.vscode/* ]] || continue ;; esac
  [ -f "$f" ] || continue
  size=$(wc -c <"$f")
  [ "$size" -gt 8000 ] || continue
  hex=$(grep -oE '0x[0-9a-fA-F]{2,}' "$f" 2>/dev/null | wc -l)
  if [ "$hex" -ge 100 ]; then bad "Obfuscated dropper-like file: $f ($size bytes, $hex hex literals)"; fi
done < <(git ls-files -z)

# 3. payloads hidden at the end of long lines in source/config files
while IFS= read -r -d '' f; do
  case "$f" in
    *lock*|*.min.*|*.map|*.json|*.svg|*.csv|*.ipynb|*.md|*.txt|*.html|*.xml|*.blade.php|*.ttf|*.woff*|*.png|*.jpg|*.jpeg|*.gif|*.ico|*.pdf) continue ;;
  esac
  [ -f "$f" ] || continue
  grep -Iq . "$f" 2>/dev/null || continue   # skip binary files (fonts, images, models)
  if awk 'length($0)>3000{found=1; exit} END{exit !found}' "$f" 2>/dev/null; then
    bad "Very long line (>3000 chars) in $f - possible hidden payload"
  fi
done < <(git ls-files -z)

# 4. blockchain-hosted payload loaders
if hits=$(git grep -nIE 'eth_getTransactionByHash|ethplorer\.io|ethereum\.publicnode\.com|api\.trongrid\.io|bsc-dataseed|fullnode\.mainnet\.aptoslabs' -- . "$SELF" 2>/dev/null) && [ -n "$hits" ]; then
  echo "$hits"; bad "Blockchain payload loader indicators found"
fi

# 5. package.json scripts that run the dropper
if hits=$(git grep -nIE '"[^"]+"[[:space:]]*:[[:space:]]*"[^"]*node[[:space:]]+(init|service)([[:space:]]|"|&)' -- ':(glob)**package.json' 2>/dev/null) && [ -n "$hits" ]; then
  echo "$hits"; bad "package.json script runs 'node init' / 'node service'"
fi

# 6. committed secrets in env files (public client-side prefixes are ignored)
while IFS= read -r f; do
  [ -f "$f" ] || continue
  case "$f" in *.example|*.sample|*.template) continue ;; esac
  if grep -vE '^[[:space:]]*(#|VITE_|NEXT_PUBLIC_|REACT_APP_|$)' "$f" | grep -qiE '(SECRET|KEY|TOKEN|PASSWORD|PASSWD|URI|URL)[A-Z_]*[[:space:]]*=[[:space:]]*[^[:space:]]'; then
    bad "Env file with possible secrets is tracked: $f (add to .gitignore, rotate the secrets, use .env.example)"
  fi
done < <(git ls-files | grep -E '(^|/)\.env([._-].*)?$')

if [ "$fail" -eq 0 ]; then echo "supply-chain guard: OK"; fi
exit "$fail"
