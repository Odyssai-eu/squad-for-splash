#!/usr/bin/env bash
# Assemble dist/Squad for Splash.app : app Swift, un Python embarque (bibliotheque standard seule), moteur
# `squad`, le tout signe. Repris de scripts/build_app.sh d'Odyssai-one, sans MLX : Splash est installe a part.
#
#   scripts/build_app.sh [--dry-run] [--out <dossier>]
#
#   --dry-run       affiche les douze etapes, n'execute rien, ne touche ni dist/ ni .build-number
#   --out <dossier> sortie (defaut : dist/ a la racine du depot ; un chemin relatif part de la racine)
#
# Variable : CODESIGN_IDENTITY (defaut : la premiere identite Developer ID du trousseau). Absente, la
# signature retombe sur ad hoc (-) avec un avertissement.
#
# Chaque execution reelle incremente .build-number : le numero de build n'est jamais ecrit en dur.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
# Premiere identite "Developer ID Application" du trousseau, sauf si CODESIGN_IDENTITY en donne une.
DEFAULT_IDENTITY="$(security find-identity -v -p codesigning 2>/dev/null \
  | sed -n 's/.*"\(Developer ID Application: [^"]*\)".*/\1/p' | sed -n 1p)"
IDENTITY="${CODESIGN_IDENTITY:-${DEFAULT_IDENTITY:--}}"
PRODUCT="SquadForSplash"
APP_NAME="Squad for Splash.app"

DRY_RUN=0
OUT="$ROOT/dist"
while [ "$#" -gt 0 ]; do
  case "$1" in
    --dry-run) DRY_RUN=1 ;;
    --out)
      if [ "$#" -lt 2 ]; then
        echo "--out demande un dossier" >&2
        exit 2
      fi
      OUT="$2"
      shift
      ;;
    -h | --help) sed -n '2,12p' "$0"; exit 0 ;;
    *) echo "option inconnue : $1" >&2; exit 2 ;;
  esac
  shift
done
case "$OUT" in
  /*) ;;
  *) OUT="$ROOT/$OUT" ;;
esac

STEP=0
WORK=""
APP=""
RES=""
PY_ROOT=""
PY_MAIN=""
VERSION=""
BUILD=""
BIN_DIR=""
FINAL="$OUT/$APP_NAME"

step() {
  STEP="$1"
  echo "==> $1. $2"
}

say() {
  echo "    $*"
}

# Commande externe : affichee et executee, ou seulement affichee en --dry-run.
run() {
  if [ "$DRY_RUN" -eq 1 ]; then
    echo "    [dry-run] $*"
    return 0
  fi
  echo "    + $*"
  "$@"
}

cleanup() {
  local rc=$?
  if [ "$DRY_RUN" -eq 0 ] && [ -n "$WORK" ] && [ -d "$WORK" ]; then
    rm -rf "$WORK"
  fi
  if [ "$rc" -ne 0 ]; then
    echo "ECHEC a l'etape $STEP (code de sortie $rc)" >&2
  fi
}
trap cleanup EXIT

# Racine de l'installation uv de Python 3.12 (deux niveaux au-dessus de bin/python3.12).
resolve_uv_python() {
  run uv python install 3.12
  if [ "$DRY_RUN" -eq 1 ]; then
    return 0
  fi
  local exe
  # --system : sans lui, uv rend le .venv du depot des qu'il existe, et la copie d'un venv n'a pas de
  # libpython : le Python embarque ne demarre pas.
  exe="$(uv python find --system 3.12)"
  PY_ROOT="$(cd "$(dirname "$exe")/.." && pwd -P)"
  if [ ! -d "$PY_ROOT/lib/python3.12" ]; then
    echo "racine Python 3.12 inattendue : $PY_ROOT" >&2
    exit 1
  fi
  say "racine uv : $PY_ROOT"
}

# Elagage du Python embarque : le moteur n'utilise que la bibliotheque standard, rien n'est installe.
prune_python() {
  local py_root="$1" libdir="$1/lib" sp="$1/lib/python3.12/site-packages" d
  if [ "$DRY_RUN" -eq 1 ]; then
    say "[dry-run] elagage de $py_root (stdlib test/idlelib/tkinter/turtledemo/ensurepip/lib2to3, Tcl/Tk, include/, share/, __pycache__, *.pyc, site-packages vide)"
    return 0
  fi
  for d in test idlelib tkinter turtledemo ensurepip lib2to3; do
    rm -rf "$libdir/python3.12/$d"
  done
  rm -rf "$libdir"/tcl* "$libdir"/tk* "$libdir"/itcl* "$libdir"/thread* \
    "$libdir"/libtcl* "$libdir"/libtk* "$libdir"/libitcl* "$libdir"/libthread*
  rm -rf "$py_root/include" "$py_root/share"
  find "$py_root" -type d -name __pycache__ -prune -exec rm -rf {} +
  find "$py_root" -type f -name '*.pyc' -delete
  rm -rf "$sp"
  mkdir -p "$sp"
  say "elagage : $py_root"
}

# Signature : chaque Mach-O un par un, du plus profond au moins profond, puis le binaire, puis le bundle.
sign_bundle() {
  local sign_id="$IDENTITY" ts_flag="--timestamp" macho="$WORK/macho.txt"
  local ordered="$WORK/ordered.txt" count=0 f
  if [ "$IDENTITY" != "-" ] && ! security find-identity -v -p codesigning | grep -F "\"$IDENTITY\"" >/dev/null; then
    echo "AVERTISSEMENT : identite '$IDENTITY' absente du trousseau : signature ad hoc (-), non distribuable." >&2
    sign_id="-"
  fi
  if [ "$sign_id" = "-" ]; then
    ts_flag=""
  fi
  while IFS= read -r f; do
    case "$(file -b "$f")" in
      *Mach-O*) printf '%s\n' "$f" ;;
    esac
  done < <(find "$APP" -type f) > "$macho"
  awk -F/ '{ print NF "\t" $0 }' "$macho" | sort -rn | cut -f2- > "$ordered"
  while IFS= read -r f; do
    if [ "$f" = "$APP/Contents/MacOS/$PRODUCT" ]; then
      continue
    fi
    codesign --force --options runtime $ts_flag --sign "$sign_id" "$f" </dev/null
    count=$((count + 1))
  done < "$ordered"
  codesign --force --options runtime $ts_flag --sign "$sign_id" "$APP/Contents/MacOS/$PRODUCT" </dev/null
  codesign --force --options runtime $ts_flag --sign "$sign_id" "$APP" </dev/null
  say "identite : $sign_id ; Mach-O signes un par un : $count (+ binaire principal, + bundle)"
}

if [ "$DRY_RUN" -eq 1 ]; then
  echo "MODE --dry-run : aucune commande n'est executee, aucun fichier n'est modifie."
fi

step 1 "Version et numero de build"
if [ ! -f "$ROOT/VERSION" ]; then
  echo "VERSION introuvable a la racine du depot" >&2
  exit 1
fi
VERSION="$(tr -d ' \t\r\n' < "$ROOT/VERSION")"
case "$VERSION" in
  "" | *[!0-9A-Za-z.+-]*)
    echo "VERSION invalide : '$VERSION'" >&2
    exit 1
    ;;
esac
BUILD_FILE="$ROOT/.build-number"
PREVIOUS=0
if [ -f "$BUILD_FILE" ]; then
  PREVIOUS="$(tr -d ' \t\r\n' < "$BUILD_FILE")"
fi
case "$PREVIOUS" in
  "" | *[!0-9]*)
    echo ".build-number invalide : '$PREVIOUS' (attendu : un entier)" >&2
    exit 1
    ;;
esac
BUILD=$((10#$PREVIOUS + 1))
say "version $VERSION, build $BUILD"
PY_VERSION="$(sed -n 's/^__version__ = "\(.*\)"$/\1/p' "$ROOT/squad/__init__.py")"
if [ "$PY_VERSION" != "$VERSION" ]; then
  echo "VERSION ($VERSION) et squad/__init__.py ($PY_VERSION) different" >&2
  exit 1
fi
if [ "$DRY_RUN" -eq 1 ]; then
  say "[dry-run] .build-number non ecrit (valeur actuelle : $PREVIOUS)"
else
  printf '%s\n' "$BUILD" > "$BUILD_FILE"
  say ".build-number = $BUILD"
fi

step 2 "Compilation Swift (release)"
run swift build -c release --package-path "$ROOT/app" --product "$PRODUCT"
if [ "$DRY_RUN" -eq 0 ]; then
  BIN_DIR="$(swift build -c release --package-path "$ROOT/app" --show-bin-path)"
  if [ ! -x "$BIN_DIR/$PRODUCT" ]; then
    echo "binaire $PRODUCT absent apres la compilation : $BIN_DIR" >&2
    exit 1
  fi
  say "binaire : $BIN_DIR/$PRODUCT"
fi

step 3 "Bundle dans un dossier de travail, puis Info.plist et PkgInfo"
if [ "$DRY_RUN" -eq 1 ]; then
  APP="<dossier-de-travail>/$APP_NAME"
  say "[dry-run] dossier de travail : mktemp -d"
  say "[dry-run] Contents/MacOS/$PRODUCT ; Contents/Info.plist depuis scripts/Info.plist.template (@VERSION@=$VERSION, @BUILD@=$BUILD) ; Contents/PkgInfo"
  say "[dry-run] cp assets/AppIcon.icns vers Contents/Resources/AppIcon.icns"
else
  WORK="$(mktemp -d)"
  APP="$WORK/$APP_NAME"
  mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
  cp "$BIN_DIR/$PRODUCT" "$APP/Contents/MacOS/$PRODUCT"
  sed -e "s/@VERSION@/$VERSION/g" -e "s/@BUILD@/$BUILD/g" "$ROOT/scripts/Info.plist.template" \
    > "$APP/Contents/Info.plist"
  printf 'APPL????' > "$APP/Contents/PkgInfo"
  cp "$ROOT/assets/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
  plutil -lint "$APP/Contents/Info.plist"
  say "bundle de travail : $APP"
fi
RES="$APP/Contents/Resources"
PY_MAIN="$RES/python"

step 4 "Python embarque (copie privee de Python 3.12, aucun paquet installe)"
if [ "$DRY_RUN" -eq 1 ]; then
  say "[dry-run] racine de uv python find --system 3.12 (uv python install 3.12 d'abord)"
  say "[dry-run] cp -RL vers $PY_MAIN"
else
  resolve_uv_python
  run cp -RL "$PY_ROOT" "$PY_MAIN"
fi

step 5 "Moteur : squad/ (sans __pycache__), VERSION et BUILD"
if [ "$DRY_RUN" -eq 1 ]; then
  say "[dry-run] cp -R squad vers $RES/engine/squad ; VERSION et BUILD dans $RES"
else
  mkdir -p "$RES/engine"
  cp -R "$ROOT/squad" "$RES/engine/squad"
  find "$RES/engine" -type d -name __pycache__ -prune -exec rm -rf {} +
  find "$RES/engine" -type f -name '*.pyc' -delete
  cp "$ROOT/VERSION" "$RES/VERSION"
  printf '%s\n' "$BUILD" > "$RES/BUILD"
  say "moteur copie dans $RES/engine/squad"
fi

step 6 "Elagage du Python embarque"
prune_python "$PY_MAIN"

step 7 "Licences : LICENSE, NOTICE et licence de Python dans Resources"
if [ "$DRY_RUN" -eq 1 ]; then
  say "[dry-run] cp LICENSE NOTICE vers Contents/Resources/ ; NOTICE, LICENSE (Apache 2.0) puis la licence de Python vers LICENSES.txt"
else
  cp "$ROOT/LICENSE" "$ROOT/NOTICE" "$RES/"
  lic="$PY_MAIN/lib/python3.12/LICENSE.txt"
  if [ ! -f "$lic" ]; then
    lic="$PY_ROOT/lib/python3.12/LICENSE.txt"
  fi
  if [ ! -f "$lic" ]; then
    echo "LICENSE.txt du Python embarque introuvable" >&2
    exit 1
  fi
  {
    cat "$ROOT/NOTICE"
    echo
    echo "------------------------------------------------------------------------"
    cat "$ROOT/LICENSE"
    echo
    echo "------------------------------------------------------------------------"
    echo "Third-party software included in the app"
    echo
    echo "Python 3.12, under the Python Software Foundation License, reproduced below. This copy of Python"
    echo "includes OpenSSL 3 (Apache License, Version 2.0, same text as above) and SQLite (public domain)."
    echo
    cat "$lic"
  } > "$RES/LICENSES.txt"
  say "licences : LICENSE, NOTICE, LICENSES.txt"
fi

step 8 "Verification d'import avant signature (environnement vide)"
if [ "$DRY_RUN" -eq 1 ]; then
  say "[dry-run] env -i HOME=\$HOME PATH=/usr/bin:/bin PYTHONPATH=$RES/engine $PY_MAIN/bin/python3.12 -c 'import squad.engine, squad.cluster, squad.discovery'"
else
  if ! env -i HOME="$HOME" PATH=/usr/bin:/bin PYTHONDONTWRITEBYTECODE=1 PYTHONPATH="$RES/engine" \
    "$PY_MAIN/bin/python3.12" -c "import squad.engine, squad.cluster, squad.discovery, squad.splash, squad.node"; then
    echo "ECHEC : l'import du moteur a echoue" >&2
    exit 1
  fi
  say "imports OK"
fi

step 9 "Signature (hardened runtime, Mach-O un par un)"
if [ "$DRY_RUN" -eq 1 ]; then
  say "[dry-run] identite : $IDENTITY si presente au trousseau, sinon ad hoc (-)"
  say "[dry-run] chaque fichier Mach-O, du plus profond au moins profond, puis Contents/MacOS/$PRODUCT, puis le bundle"
else
  sign_bundle
fi

step 10 "Verification de la signature"
if [ "$DRY_RUN" -eq 1 ]; then
  say "[dry-run] codesign --verify --deep --strict --verbose=2 \"$APP\""
else
  codesign --verify --deep --strict --verbose=2 "$APP"
  say "codesign --verify : OK"
  echo "    spctl (informatif, pas de notarisation a ce stade) :"
  spctl --assess --type execute -vv "$APP" 2>&1 || true
fi

step 11 "Installation dans $OUT et tailles"
if [ "$DRY_RUN" -eq 1 ]; then
  say "[dry-run] mv bundle de travail vers \"$FINAL\" (remplace l'ancien)"
else
  mkdir -p "$OUT"
  rm -rf "$FINAL"
  mv "$APP" "$FINAL"
  say "installe : $FINAL"
  du -sh "$FINAL" "$FINAL/Contents/Resources/python" "$FINAL/Contents/Resources/engine"
fi

step 12 "Resume"
if [ "$DRY_RUN" -eq 1 ]; then
  say "[dry-run] la ligne OK serait affichee ici"
  exit 0
fi
echo "OK -> $FINAL v$VERSION (build $BUILD)"
