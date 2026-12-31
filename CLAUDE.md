# Brief pour Claude : application mobile du Caliper

Lis ce fichier en premier, puis `docs/BLE_PROTOCOL.md` (le contrat avec le pied a coulisse) et `docs/ROADMAP.md`.
Reponds a l'utilisateur (Lucas) en **francais**. Les textes de l'interface sont en francais.

## Le projet en deux phrases
Lucas construit un **pied a coulisse numerique connecte** (le « Caliper ») : une carte ESP32-P4 avec un ecran AMOLED rond, un capteur
magnetique lineaire AS5311 sur la regle, et une puce radio ESP8684 qui fait du Bluetooth LE. Cette application (Android **et** iPhone)
**augmente ses capacites** : le telephone fait ce que le pied a coulisse ne peut pas faire (photo, IA, base de references, export de fichiers).

## Qui fait quoi (deux sessions Claude en parallele)
| Depot | Contenu | Qui |
|---|---|---|
| `esp32p4-mipi-test` | firmware du Caliper (ESP-IDF, LVGL), carte, Bluetooth cote pied a coulisse | l'autre session Claude (firmware) |
| **`caliper-app`** (ce depot) | application Flutter Android + iOS | **toi** |

Le **protocole Bluetooth est le contrat** entre les deux : `docs/BLE_PROTOCOL.md` fait foi.
* Ne le change pas dans ton coin. Si tu as besoin d'un nouveau message, ajoute une entree dans `docs/PROTOCOL_CHANGES.md`
  (propose le format exact) et **dis-le a Lucas** : c'est lui qui fait passer la demande a la session firmware.
* Ne touche pas au firmware. Tu n'en as pas besoin : le mode demo (ci-dessous) remplace le materiel pour developper l'interface.
* La version du protocole est dans l'en-tete de `docs/BLE_PROTOCOL.md` (v1). Verifie-la si l'app parait incompatible.

## Ce que le Caliper fait deja (protocole v1)
Nom « Caliper », service `7f3b0001-9c2e-4a52-8f1e-5b1c0a7d11e0`, caracteristique **Measure** (notify : position en 1/100 mm, unite, charge,
batterie, compteur), caracteristique **Command** (write : 1 zero, 2 mm/pouces, 3 bip), plus le service Batterie standard. ~10 notifications par
seconde quand ca bouge. Pas d'appairage. Une seule connexion a la fois. Details et formats d'octets : `docs/BLE_PROTOCOL.md`.
Deja ecrit : `lib/ble/caliper_client.dart` (scan, connexion, notifications, commandes, **mode demo**), `lib/models/measurement.dart`
(decodage, teste dans `test/`), `lib/ui/home_page.dart` (ecran de connexion + mesure en direct + Zero / unite / Bip).

## Ce que Lucas veut construire (par ordre de priorite)
1. **Liaison en direct** : connexion fiable, mesure en direct, commandes, batterie. (Squelette present : a solidifier, reconnexion auto, etc.)
2. **Base de references normalisees** : retrouver des composants en mesurant avec le Caliper : courroies (pas, largeur, longueur), poulies et
   pignons (module, nombre de dents, alesage), roulements a billes (series ISO 6000 / 6200 / 6300 : alesage, diametre exterieur, largeur),
   etc. L'utilisateur mesure une cote, l'app propose les references qui correspondent (avec tolerance). Donnees locales (JSON dans `assets/`),
   extensibles.
3. **Photo d'une plaque vers DXF avec mesure guidee** (le gros morceau) :
   * l'utilisateur photographie une plaque plane ;
   * une IA de vision (par exemple l'API Claude avec une image) en extrait la geometrie : contour, trous, lumieres, entraxes, avec des cotes
     **symboliques** (A, B, C, D...) ;
   * l'app demande alors a l'utilisateur de **mesurer chaque cote avec le Caliper** (« Mesurez A », puis B, ...). La mesure revient par
     Bluetooth quand l'utilisateur confirme sur le Caliper ; (message « demande de mesure » et « mesure capturee » : voir la section « Planned »
     de `docs/BLE_PROTOCOL.md`, a implementer cote firmware, **a demander**, voir plus haut) ;
   * l'app construit le DXF aux **vraies dimensions** (LINE / ARC / CIRCLE) et l'exporte / le partage.
   Points d'attention : la photo n'a pas d'echelle (utiliser au moins une cote mesuree pour mettre a l'echelle), perspective, la cle d'API ne doit
   **jamais** etre dans le code ni dans git (saisie dans les reglages, stockage securise).

## Plateformes : Android d'abord, iPhone ensuite (mais garde-le possible)
Lucas developpe et teste sur **Android** pour l'instant, mais l'application doit rester **compatible iPhone** : il fera l'iOS plus tard (sur un Mac).
Pour ne pas se fermer la porte :
* du Dart pur et des packages qui supportent **Android et iOS** (verifie la page du package avant d'ajouter une dependance) ; pas de code Android-only sans garde `Platform.isAndroid`.
* Bluetooth : sur iOS on n'a **pas d'adresse MAC** (utilise `device.remoteId`, un UUID propre au telephone), la permission est `NSBluetoothAlwaysUsageDescription`
  (deja ajoutee par `tool/setup`), et le scan filtre sur l'UUID du service (c'est deja le cas).
* ne mets pas de logique metier dans les fichiers de plateforme (`android/`, `ios/`) : tout dans `lib/`.
* quand tu ajoutes une fonction qui depend du systeme (camera, fichiers, partage, stockage securise), choisis un plugin qui existe pour les deux plateformes et note-le.

## Regles de travail
* Flutter / Dart, le plus simple possible : `ChangeNotifier` + `ListenableBuilder` pour l'etat, peu de dependances (justifie chaque ajout).
  `flutter_blue_plus` est epingle en 1.x (la 2.x a change `connect()`).
* Une fonctionnalite par commit, messages clairs. `flutter analyze` et `flutter test` doivent passer avant chaque commit.
* Garde le **mode demo** fonctionnel : il permet de travailler l'interface sans le Caliper.
* Teste le decodage des octets (`test/`) des que tu touches au protocole.
* Android : permissions Bluetooth deja ajoutees par `tool/setup.ps1` (API 31+ : SCAN / CONNECT). iOS : `NSBluetoothAlwaysUsageDescription`.
  **iOS ne se compile que sur un Mac avec Xcode** (ou un CI macOS : Codemagic, GitHub Actions `macos-latest`). Sous Windows, on construit et teste
  sur Android ; ne promets pas un build iOS sans Mac.
* Pas de secrets dans le depot (voir `.gitignore`).

## Premiers pas sur une machine neuve
1. Installer Flutter et un telephone en debogage USB (https://docs.flutter.dev/get-started/install).
2. `powershell -ExecutionPolicy Bypass -File tool\setup.ps1` (Windows) ou `bash tool/setup.sh` : genere `android/` et `ios/`, ajoute les permissions Bluetooth.
3. `flutter analyze ; flutter test ; flutter run`. Sans Caliper : bouton « Essayer sans Caliper (demo) ».
4. Premier vrai test avec le materiel : le Caliper doit etre allume ; l'app le cherche par UUID de service et se connecte.

## L'IA de CAO s'appelle « Vernier » et a des versions
* Versions dans `server/ai_versions/versions.json` (mode d'emploi : `server/ai_versions/README.md`). La version en service est
  `server/cad_ai.py` ; les anciennes sont figees dans `server/ai_versions/<id>/`. Les nouvelles se mettent au point dans `bench/versions/`.
* Chaque reponse du serveur dit `ai_version` / `ai_name` ; l'app les note dans le projet (`aiVersions`) et sous chaque bulle,
  et la bibliotheque affiche « Vernier 0.2 ». Les projets d'avant le 31/12/2026 11 h sont comptes « Vernier 0.0 ».
* Mode developpeur (Mon compte) : bouton « Refaire avec une autre version de l'IA » dans un projet = nouveau projet avec la
  meme premiere demande et les memes photos, qui demande toujours la version choisie (`aiPinned`).

## Deux PC (bureau et maison) : ne pas perdre la bibliotheque
La bibliotheque (projets, engrenages, plaques, photos, fichiers 3D) est **sur le telephone**, dans les donnees de l'app.
Android refuse de mettre a jour une app signee avec une autre cle, et la desinstaller efface la bibliotheque.
* Les deux PC signent avec **la meme cle** : `private/signing/` (hors git, copie dans `OneDrive - LOSUD\Caliper-prive\signing`).
  `android/app/build.gradle.kts` l'utilise si elle est la ; sinon il prend la cle debug du PC (a eviter).
* Sur un PC neuf : copier ce dossier `signing` dans `private/`, ainsi que `private/cad.json`.
* Mettre a jour le telephone **uniquement** avec `tool\install_apk.ps1` : sauvegarde dans `private/backups/`, jamais de desinstallation,
  `-Restore <fichier.tar>` pour remettre une sauvegarde.
* Ne jamais desinstaller l'app pour contourner une erreur de signature.

## Etat connu et limites a savoir
* Ce code a ete ecrit **sans pouvoir le compiler** sur la machine de creation (pas de Flutter installe) : la premiere chose a faire est
  `flutter analyze` et corriger ce qui sort (les API de `flutter_blue_plus` 1.x ont ete utilisees de memoire).
* Le signal Bluetooth du Caliper est faible (RSSI -70 a -78 dBm a courte distance : antenne a verifier cote materiel). Prevoir des reconnexions.
* Quand le Caliper s'eteint (bouton secondaire maintenu 3 s), la connexion tombe : l'app doit l'afficher proprement.
