# Feuille de route de l'application

Etat : **0.1 squelette** (connexion + mesure en direct + commandes + mode demo). Rien n'est encore compile ni teste sur un telephone.

## 1. Liaison en direct (squelette present, a solidifier)
- [ ] Faire passer `flutter analyze` / `flutter test` ; premier test sur Android avec un vrai Caliper.
- [ ] Permissions : demande propre au demarrage (Android 12+ : « appareils a proximite »), message clair si refusee.
- [ ] Reconnexion automatique, affichage « Caliper eteint » quand la liaison tombe.
- [ ] Journal de mesures (liste avec horodatage), copier / partager en CSV.

## 2. Base de references normalisees
- [ ] Format de donnees JSON dans `assets/references/` (roulements, courroies, poulies, pignons, vis...).
- [ ] Recherche par cote mesuree avec tolerance (alesage / exterieur / largeur).
- [ ] Ecran « Mesurer pour identifier » : la mesure en direct filtre la liste.
- [ ] Ajouter ses propres references.

## 3. Photo d'une plaque vers DXF, avec mesure guidee
- [ ] Photo (camera / galerie), correction de perspective simple.
- [ ] Appel a une IA de vision : renvoie un JSON (contour, trous, lumieres) avec des cotes symboliques A, B, C...
- [ ] **Protocole** (a demander cote firmware) : demande de mesure d'une cote et retour de la mesure capturee (voir `BLE_PROTOCOL.md`, « Planned »).
- [ ] Assistant « Mesurez A, puis B... » avec la valeur qui arrive quand l'utilisateur confirme sur le Caliper.
- [ ] Construction du DXF aux vraies dimensions (LINE / ARC / CIRCLE), export et partage.
- [ ] Reglage de la cle d'API (saisie par l'utilisateur, stockage securise, jamais dans git).

## Hors perimetre pour l'instant
Appairage / chiffrement Bluetooth, mise a jour du firmware depuis l'app, version tablette.
