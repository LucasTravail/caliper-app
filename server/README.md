# Serveur CAO (Claude + CadQuery)

L'app envoie une description, le serveur fait ecrire du code CadQuery par Claude, l'execute dans un processus isole,
corrige tout seul s'il y a une erreur (3 essais) et renvoie la piece en STEP (pour la CAO) et STL (pour l'affichage).
La cle Anthropic reste sur le serveur ; l'app n'a qu'un **jeton** d'acces.

## Mettre en ligne (petit VPS Linux, 4 Go de RAM conseilles)
1. Louer un VPS (Hetzner, OVH, Scaleway... Ubuntu) et installer Docker : `curl -fsSL https://get.docker.com | sh`
2. Copier ce dossier `server/` sur le VPS (`scp -r server user@IP:~/cad`), puis dans `~/cad` :
   `cp .env.example .env` et remplir :
   * `ANTHROPIC_API_KEY` : votre cle ;
   * `CAD_TOKENS` : un jeton par personne/appareil (`openssl rand -hex 24`) ;
   * `DOMAIN` : votre nom de domaine, ou `IP-AVEC-TIRETS.sslip.io` (ex. `203-0-113-7.sslip.io`) : le HTTPS est automatique (Caddy).
3. `docker compose up -d --build`
4. Test : `curl https://VOTRE-DOMAINE/health` doit repondre `{"ok":true}`.
5. Dans l'app : CAO par IA > icone serveur > adresse `https://VOTRE-DOMAINE` + jeton.

Retirer l'acces a quelqu'un : enlever son jeton de `CAD_TOKENS`, puis `docker compose up -d`.

## Page web (chat + vue 3D), sur le PC
Ouvrir `http://localhost:8765` : decrire la piece (texte, voix, photo collee), la tourner, choisir des faces, modifier le code a la main (bouton Code > Executer), STEP / STL, projets enregistres dans `server/projects/`. Sans jeton sur le PC du serveur ; depuis un autre appareil, la page demande le jeton.

## Le pied a coulisse sur le PC (Bluetooth du PC)
`caliper_hub.py` + l'adresse WebSocket `/caliper` : le serveur scanne, se connecte au Caliper avec le Bluetooth du PC (bleak) et relaie les octets du protocole. La version Windows de l'app (fenetre de la taille de l'ecran du telephone) s'y branche toute seule (`CaliperClient.bridgeUrl`, defaut `ws://127.0.0.1:8765/caliper`, a changer avec `--dart-define=CALIPER_BRIDGE=...`).
Une seule connexion Bluetooth a la fois : le Caliper ne doit pas etre connecte au telephone. Lancer l'app : `flutter run -d windows --dart-define-from-file=private/cad.json` (le « Mode developpeur » de Windows doit etre active : Parametres > Pour les developpeurs). Mise a jour du firmware impossible par ce chemin.

## Version actuelle : serveur sur le PC de Lucas (reseau local)
* Fichiers prives (hors git) : `server/.env` (cle Anthropic + jeton), `private/cad.json` (adresse + jeton integres a l'app), `server/.venv`.
* Demarrer : `powershell -File server\start.ps1` (ou double-clic sur `server\start-hidden.vbs`, sans fenetre). Journal : `server\server.log`.
* Le telephone doit etre sur le meme Wi-Fi que le PC (adresse `http://192.168.1.121:8765`). Pare-feu Windows, une fois, en administrateur :
  `New-NetFirewallRule -DisplayName "Caliper CAO (8765)" -Direction Inbound -Protocol TCP -LocalPort 8765 -Action Allow -RemoteAddress LocalSubnet -Profile Any`
* Construire l'app avec l'adresse et le jeton integres (rien a saisir) :
  `powershell -ExecutionPolicy Bypass -File tool\install_apk.ps1` (construit, sauvegarde la bibliotheque du telephone dans `private/backups/`, installe).
  Il exige la cle commune `private/signing/` : voir « Deux PC » dans `CLAUDE.md`.
  Ne jamais publier cet APK (le depot est public, l'APK contient le jeton).

## Essai sur le PC
```
pip install -r requirements.txt
set ANTHROPIC_API_KEY=...  &  set CAD_TOKENS=essai
uvicorn app:app --port 8765
python -m unittest test_sandbox
```

## Securite
* Le code de l'IA passe un filtre (imports limites a `cadquery` et `math`, pas de fichier ni de `__...__`) puis tourne dans un
  processus separe sans aucun secret, limite en memoire / temps, dans un conteneur sans droits, systeme de fichiers en lecture seule.
* Limite : 60 demandes par heure et par jeton (`CAD_RATE_PER_HOUR`), 2 constructions en parallele (`CAD_CONCURRENCY`).
* Modele : `CAD_MODEL` (par defaut `claude-sonnet-5-5`).
