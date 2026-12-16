# Swyp

[English](README.md)

[![Tests](https://github.com/MLaminekane/swyp/actions/workflows/tests.yml/badge.svg)](https://github.com/MLaminekane/swyp/actions/workflows/tests.yml)

Clavier iPhone et iPad en Swift 6 et SwiftUI (iOS 17+), en français, en anglais et en espagnol.

<p align="center">
  <img src="docs/typing.png" width="24%" alt="Frappe avec suggestions">
  <img src="docs/ai.png" width="24%" alt="Actions IA">
  <img src="docs/editor.png" width="24%" alt="Éditeur de code">
  <img src="docs/theme.png" width="24%" alt="Thème Iris en mode sombre">
</p>

- Frappe AZERTY, QWERTY ou QWERTZ, glissement, suggestions et autocorrection, sans serveur
- Emojis, GIF, snippets, historique du presse-papiers, trackpad sur la barre d'espace
- Actions IA sur le texte et le code : Apple Intelligence, ou Claude, OpenAI et DeepSeek avec ta propre clé
- Éditeur de code intégré, thèmes, mode une main

## Comment ça marche

- **Glissement.** Chaque mot a un chemin idéal qui passe par le centre de ses touches. Le tracé du doigt est ramené à 32 points et comparé à ce chemin, les lettres sont alignées dans l'ordre par programmation dynamique, puis le résultat est pondéré par la probabilité du mot dans le contexte.
- **Prédiction.** Les fréquences des mots, des paires et des triplets viennent des phrases de Tatoeba. Elles sont dans un fichier SQLite en lecture seule, projeté en mémoire, car iOS laisse très peu de mémoire à un clavier.
- **Toucher.** Une seule surface multi-touch UIKit couvre les touches SwiftUI. Chaque touche réagit sur toute sa cellule : il n'y a pas de zone morte entre les touches.
- **IA.** Apple Intelligence et les services externes passent par la même interface en streaming. Rien n'est envoyé tant que tu ne lances pas une action.

## Installer sur ton iPhone

Il faut un Mac avec Xcode 27 et [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`).

1. Connecte ton Apple ID dans Xcode › Réglages › Apple Accounts. Un compte gratuit suffit.
2. Branche l'iPhone et active Réglages › Confidentialité et sécurité › Mode développeur.
3. Lance `./build.sh`.
4. Sur l'iPhone, active **Swyp** et **Autoriser l'accès complet** dans Réglages › Swyp › Claviers.
5. Dans un champ de texte, maintiens 🌐 et choisis **Swyp**.

Avec un compte gratuit, l'app expire au bout de 7 jours (relance `./build.sh`), la synchro iCloud est désactivée, et il faut approuver le certificat dans Réglages › Général › VPN et gestion de l'appareil.

Au premier lancement, `build.sh` crée `Config/Local.xcconfig` avec ton équipe et un identifiant unique. Ce fichier reste sur ton Mac.

## Développer

```bash
./build.sh check     # compile sans signer
./build.sh test      # tests unitaires
./build.sh sim       # lance l'app dans le simulateur
./build.sh project   # génère Swyp.xcodeproj pour Xcode
```

Le projet Xcode est généré : modifie `project.yml`, pas le `.xcodeproj`.

Les textes sont écrits en français dans le code et traduits en anglais et en espagnol dans `SharedKit/Localization/Localizable.xcstrings`. L'app et le clavier suivent la langue de l'iPhone.

| Dossier | Contenu |
|---|---|
| `KeyboardExtension/` | Le clavier |
| `KeyboardApp/` | L'app de réglages |
| `SharedKit/` | Le moteur partagé : dispositions, prédiction, glissement, IA, stockage |
| `Tools/` | Scripts qui génèrent les modèles de langue et les emojis |

## Données

Swyp n'a pas de serveur. Les mots appris, les snippets et le presse-papiers restent sur l'appareil, sauf si tu actives la synchro iCloud, qui n'inclut pas le presse-papiers. Les clés API sont dans le Keychain. Un service d'IA externe ne reçoit du texte que lorsque tu lances une action, et la recherche de GIF passe par KLIPY.

## Licence

Code sous licence [MIT](LICENSE). Les données de langue et d'emojis ont leurs propres licences : voir [NOTICE.md](NOTICE.md).
