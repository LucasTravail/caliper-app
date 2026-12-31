# Versions de l'IA de CAO : « Vernier »

La version en service (`current`) est le `cad_ai.py` / `runner.py` du dossier `server/` (son `dir` est vide).
Les versions precedentes sont figees ici, chacune dans son dossier (`cad_ai.py`, `runner.py`, `settings.json` = modele Claude).
L'app note dans chaque projet la version qui a repondu ; en mode developpeur elle peut refaire un projet avec une autre version.

Mettre une nouvelle version en service (par exemple 0.3, mise au point dans `bench/versions/v0.3`) :
1. figer la version en service : copier `server/cad_ai.py`, `server/runner.py` dans `ai_versions/0.2/` avec son `settings.json`,
   et mettre `"dir": "0.2"` sur sa ligne de `versions.json` ;
2. copier `bench/versions/v0.3/cad_ai.py` et `runner.py` dans `server/` ;
3. ajouter `{"id": "0.3", "dir": "", ...}` a `versions.json` et mettre `"current": "0.3"` ;
4. tests du serveur, puis `gcloud run deploy caliper-cad --source . --region europe-west1`.
