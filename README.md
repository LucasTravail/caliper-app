# Caliper : application mobile (Android + iPhone)

Application compagnon du pied a coulisse numerique « Caliper » (ESP32-P4 + capteur magnetique AS5311 + radio Bluetooth LE).
Flutter : un seul code pour Android et iOS. Etat : **squelette 0.1**, mesure en direct et commandes, mode demo ; voir `docs/ROADMAP.md`.

## Pourquoi Flutter
Un seul code Dart pour Android et iPhone, un plugin Bluetooth LE mature (`flutter_blue_plus`), et un bon outillage dans VS Code
(extensions Flutter et Dart). Attention : **iOS ne se compile que sur un Mac avec Xcode** (ou un CI macOS) ; sous Windows on construit et on teste sur Android.

## Plateformes
Android d'abord (developpement et tests), **iPhone ensuite** : le code est ecrit pour rester compatible (Dart pur, packages Android + iOS, rien de metier dans `android/` ni `ios/`).
Le build iOS demande un Mac avec Xcode, ce sera pour plus tard.

## Demarrage
1. Installer Flutter : https://docs.flutter.dev/get-started/install (et activer le debogage USB sur le telephone Android).
2. Generer les dossiers de plateforme et ajouter les permissions Bluetooth :
   * Windows : `powershell -ExecutionPolicy Bypass -File tool\setup.ps1`
   * macOS / Linux : `bash tool/setup.sh`
3. `flutter analyze` , `flutter test` , `flutter run`
4. Sans pied a coulisse : bouton « Essayer sans Caliper (demo) ».

## Contenu
| Chemin | Role |
|---|---|
| `lib/ble/caliper_protocol.dart` | UUID et codes de commande du protocole |
| `lib/ble/caliper_client.dart` | scan, connexion, notifications, commandes, mode demo |
| `lib/models/measurement.dart` | decodage d'une notification de mesure (8 octets) |
| `lib/ui/home_page.dart` | ecran de connexion + mesure en direct |
| `docs/BLE_PROTOCOL.md` | le protocole Bluetooth (contrat avec le firmware) |
| `docs/ROADMAP.md` | fonctions prevues : liaison, references normalisees, photo vers DXF |
| `CLAUDE.md`, `docs/FIRST_PROMPT.md` | brief pour une session Claude qui travaille sur ce depot |

Le firmware du Caliper est dans un autre depot (`esp32p4-mipi-test`). Le protocole est le seul point de contact entre les deux.
