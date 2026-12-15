#!/bin/bash
# Construit Swyp depuis le terminal, sans ouvrir Xcode.
#   ./build.sh           compile, signe et installe sur l'iPhone branché (ou en Wi-Fi)
#   ./build.sh check     compile pour le simulateur sans signer (vérification rapide)
#   ./build.sh test      lance les tests unitaires sur un simulateur
#   ./build.sh sim       installe et lance l'app sur un simulateur
#   ./build.sh project   génère seulement Swyp.xcodeproj (pour ouvrir Xcode)
# Variables facultatives : SWYP_TEAM (Team ID), SWYP_DEVICE (UDID ou identifiant de l'iPhone).
# Réglages propres à ta copie : Config/Local.xcconfig (ignoré par git), créé au premier ./build.sh.
set -euo pipefail
cd "$(dirname "$0")"

# Les outils de compilation d'Xcode.app (même si xcode-select pointe ailleurs).
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"

PROJECT=Swyp.xcodeproj
SCHEME=Swyp
DERIVED=build/DerivedData

command -v xcodegen >/dev/null || { echo "❌ XcodeGen manquant : brew install xcodegen"; exit 1; }

# Valeur d'un réglage de Config/Local.xcconfig (vide si absent).
LOCAL=Config/Local.xcconfig
local_value() {
    [ -f "$LOCAL" ] || return 0
    sed -n "s/^ *$1 *= *\([^ ]*\).*/\1/p" "$LOCAL" | head -1
}

generate_project() {
    SWYP_BUNDLE_ID=$(local_value APP_BUNDLE_ID)
    export SWYP_BUNDLE_ID="${SWYP_BUNDLE_ID:-com.example.swyp}"
    SWYP_ICLOUD=$(local_value SWYP_ICLOUD)
    export SWYP_ICLOUD="${SWYP_ICLOUD:-NO}"
    xcodegen generate --quiet
}

# Premier simulateur iPhone disponible.
simulator_id() {
    xcrun simctl list devices available -j | python3 -c '
import json, sys
for runtime, devices in json.load(sys.stdin)["devices"].items():
    if "iOS" in runtime:
        for d in devices:
            if d["name"].startswith("iPhone"):
                print(d["udid"]); sys.exit()'
}

# Team ID : variable, Config/Local.xcconfig, ou compte connecté dans Xcode › Réglages › Apple Accounts
# (équipe payante en priorité). Le certificat est créé au premier build par -allowProvisioningUpdates.
team_id() {
    if [ -n "${SWYP_TEAM:-}" ]; then echo "$SWYP_TEAM"; return; fi
    local saved
    saved=$(local_value DEVELOPMENT_TEAM)
    if [ -n "$saved" ]; then echo "$saved"; return; fi
    defaults export com.apple.dt.Xcode - 2>/dev/null | python3 -c '
import plistlib, sys
try:
    prefs = plistlib.loads(sys.stdin.buffer.read())
except Exception:
    sys.exit()
teams = [t for ts in prefs.get("IDEProvisioningTeamByIdentifier", {}).values() for t in ts]
teams.sort(key=lambda t: t.get("isFreeProvisioningTeam", True))
if teams:
    print(teams[0]["teamID"])'
}

# « YES » si l'équipe est payante : iCloud n'existe pas avec un compte gratuit.
team_is_paid() {
    defaults export com.apple.dt.Xcode - 2>/dev/null | python3 -c '
import plistlib, sys
try:
    prefs = plistlib.loads(sys.stdin.buffer.read())
except Exception:
    prefs = {}
teams = [t for ts in prefs.get("IDEProvisioningTeamByIdentifier", {}).values() for t in ts]
print("YES" if any(t["teamID"] == sys.argv[1] and not t.get("isFreeProvisioningTeam", True) for t in teams) else "NO")' "$1"
}

# Complète Config/Local.xcconfig sans toucher aux valeurs déjà choisies.
# L'identifiant dérive du Team ID : unique chez Apple, sans rien avoir à inventer.
write_local() {
    local team=$1
    touch "$LOCAL"
    [ -z "$(tail -c1 "$LOCAL")" ] || echo >> "$LOCAL"
    [ -n "$(local_value DEVELOPMENT_TEAM)" ] || echo "DEVELOPMENT_TEAM = $team" >> "$LOCAL"
    [ -n "$(local_value APP_BUNDLE_ID)" ] ||
        echo "APP_BUNDLE_ID = com.swyp.t$(echo "$team" | tr '[:upper:]' '[:lower:]')" >> "$LOCAL"
    [ -n "$(local_value SWYP_ICLOUD)" ] || echo "SWYP_ICLOUD = $(team_is_paid "$team")" >> "$LOCAL"
}

# iPhone/iPad jumelé : affiche « identifiant-CoreDevice UDID », câble USB en priorité.
device_info() {
    local json
    json=$(mktemp)
    xcrun devicectl list devices --json-output "$json" >/dev/null 2>&1 || true
    python3 -c '
import json, os, sys
try:
    devices = json.load(open(sys.argv[1]))["result"]["devices"]
except Exception:
    sys.exit()
wanted = os.environ.get("SWYP_DEVICE")
rank = {"wired": 0, "localNetwork": 1}
candidates = []
for d in devices:
    hw, conn = d.get("hardwareProperties", {}), d.get("connectionProperties", {})
    if hw.get("platform") != "iOS" or not hw.get("udid") or conn.get("pairingState") != "paired":
        continue
    if wanted and wanted not in (d["identifier"], hw["udid"]):
        continue
    candidates.append((rank.get(conn.get("transportType"), 2), d["identifier"], hw["udid"]))
if candidates:
    _, identifier, udid = min(candidates)
    print(identifier, udid)' "$json"
    rm -f "$json"
}

case "${1:-device}" in
project)
    generate_project
    echo "✅ Swyp.xcodeproj généré"
    ;;
check)
    generate_project
    xcodebuild -project "$PROJECT" -scheme "$SCHEME" -configuration Debug \
        -destination 'generic/platform=iOS Simulator' -derivedDataPath "$DERIVED" \
        CODE_SIGNING_ALLOWED=NO -quiet build
    echo "✅ Compilation OK"
    ;;
test)
    generate_project
    SIM=$(simulator_id)
    [ -n "$SIM" ] || { echo "❌ Aucun simulateur iPhone installé"; exit 1; }
    xcodebuild -project "$PROJECT" -scheme "$SCHEME" -destination "id=$SIM" \
        -derivedDataPath "$DERIVED" CODE_SIGNING_ALLOWED=NO -quiet test
    echo "✅ Tests OK"
    ;;
sim)
    generate_project
    SIM=$(simulator_id)
    [ -n "$SIM" ] || { echo "❌ Aucun simulateur iPhone installé"; exit 1; }
    xcodebuild -project "$PROJECT" -scheme "$SCHEME" -configuration Debug -destination "id=$SIM" \
        -derivedDataPath "$DERIVED" CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY=- DEVELOPMENT_TEAM= -quiet build
    xcrun simctl boot "$SIM" 2>/dev/null || true
    open -a Simulator
    xcrun simctl install "$SIM" "$DERIVED/Build/Products/Debug-iphonesimulator/KeyboardApp.app"
    xcrun simctl launch "$SIM" "$SWYP_BUNDLE_ID" >/dev/null
    echo "✅ Lancé dans le simulateur"
    ;;
device)
    TEAM=$(team_id)
    if [ -z "$TEAM" ]; then
        echo "❌ Team ID introuvable."
        echo "   Une seule fois : Xcode › Réglages › Apple Accounts › connecte ton Apple ID."
        echo "   Ou : SWYP_TEAM=ABCDE12345 ./build.sh"
        exit 1
    fi
    read -r DEVICE UDID <<< "$(device_info)" || true
    if [ -z "${DEVICE:-}" ]; then
        echo "❌ Aucun iPhone trouvé. Branche-le en USB, déverrouille-le et accepte « Faire confiance »."
        exit 1
    fi
    write_local "$TEAM"
    generate_project
    # Compiler pour cet iPhone précis permet à Xcode de l'enregistrer sur le compte
    # et de l'ajouter au profil de signature (-allowProvisioningDeviceRegistration).
    # Release : code optimisé (le swipe et les suggestions sont bien plus rapides qu'en Debug).
    xcodebuild -project "$PROJECT" -scheme "$SCHEME" -configuration Release \
        -destination "id=$UDID" -derivedDataPath "$DERIVED" \
        -allowProvisioningUpdates -allowProvisioningDeviceRegistration \
        DEVELOPMENT_TEAM="$TEAM" -quiet build
    APP="$DERIVED/Build/Products/Release-iphoneos/KeyboardApp.app"
    xcrun devicectl device install app --device "$DEVICE" "$APP"
    echo "✅ Installé sur l'iPhone. Active le clavier : Réglages › Swyp › Claviers."
    ;;
*)
    echo "Usage : ./build.sh [project|check|test|sim|device]"; exit 1
    ;;
esac
