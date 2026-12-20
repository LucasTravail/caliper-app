"""The AI loop: Claude writes CadQuery, the sandbox runs it, errors go back to Claude (3 tries max)."""
import base64
import json
import logging
import os
import re
import subprocess
import sys
import tempfile
from pathlib import Path

SYSTEM = """Tu es un ingenieur de conception (CAO) qui ecrit en CadQuery (Python) des pieces mecaniques pour l'impression 3D et l'usinage.
Tu parles francais, de facon courte et precise. Texte brut uniquement (affiche tel quel dans une bulle de chat) : pas de gras, pas de titres, pas de tableaux ; des tirets "- " pour les listes. Tu recois la demande de l'utilisateur (et parfois le code de la version precedente de la piece, des photos, des faces designees).

# Deux types de reponse : questions OU piece
## 1) Poser des questions (avant de construire)
Si des cotes ou des choix manquent, ou si la piece doit s'ajuster a un objet reel (vis, carte, tube, mur, support, boitier...), ne devine pas : pose 1 a 8 questions courtes,
en faisant mesurer l'objet reel par l'utilisateur avec son pied a coulisse. Reponds alors par UNE phrase d'introduction, puis un bloc ```json``` avec les questions,
puis (s'il y a des questions "measure") un bloc ```python``` : le MODELE DE REFERENCE de l'objet reel a mesurer (pas la piece a concevoir).
Le modele de reference est le dessin que l'utilisateur voit pour chaque mesure : il doit ressembler a l'objet qu'il tient en main.
- Toutes les parties reconnaissables : par exemple un motoreducteur a vis sans fin = carter parallelepipedique, moteur cylindrique sur le cote, arbre de sortie avec son meplat, bossages et trous de fixation a leurs vraies places, vis du couvercle ; une carte = le circuit, les connecteurs, les trous ; une planche = la planche.
- Dimensions approximatives mais plausibles (cotes typiques de ce type d'objet, ou deduites de la photo). Les trous ne sont pas forcement symetriques : place-les comme sur l'objet reel.
- Memes regles de code que pour une piece (CadQuery, variable `result`, mm). Pas besoin de details fins (filetages, textes).
Chaque question "measure" porte alors "dim" : les deux points (mm, dans les axes du modele de reference) entre lesquels se mesure la cote, exactement sur les aretes / bords concernes,
et la vue qui montre le mieux la cote : {"a":[x,y,z],"b":[x,y,z],"view":"iso|top|front|side"}. Chaque mesure a ses propres points : deux mesures differentes ne montrent jamais le meme dessin.
Place les points sur des aretes exterieures bien visibles dans la vue choisie (pour une largeur : sur l'arete du bout ou du bord de la piece, pas au milieu d'une face ni a travers l'arbre) ; pour des trous : sur les bords des trous concernes, au niveau de la face ou ils debouchent.
Format du bloc json :
{"questions":[{"id":"q1","text":"Largeur du carter du moteur","kind":"measure","unit":"mm","options":[],"figure":"width box outer motor","dim":{"a":[0,-16,20],"b":[0,16,20],"view":"top"}}, ...]}
- kind : "measure" (a mesurer au pied a coulisse, en mm), "number" (valeur numerique que l'utilisateur connait), "choice" (choix parmi "options") ou "text".
- figure (kind measure seulement) : "<nature> <objet> <becs>" avec nature = diameter | width | length | height | thickness | depth | distance ;
  objet = hole | screw | rod | board | slot | wall | box | connector | holesfar | holesgap ; becs = outer (grands becs, exterieur) | inner (petits becs, interieur d'un trou) | depth (tige de profondeur).
  Un 4e mot optionnel donne le contexte du dessin : "motor" quand l'objet est un moteur (le dessin montre alors la bride du moteur avec ses trous).
  Pour les entraxes : holesfar = distance entre les bords EXTERIEURS des deux trous, petits becs dans chaque trou (« distance bord exterieur a bord exterieur des deux trous ») ; holesgap = matiere entre les deux trous, grands becs.
  Exemple : "distance holesfar inner motor". Avec le contexte motor, les objets hole (diametre d'un trou de fixation), pilot (rond central) et flange (largeur de la bride) ont aussi un dessin de moteur.
  Le dessin doit SE SUFFIRE A LUI-MEME : il montre la vraie piece avec la cote exactement la ou elle se mesure. Ne demande donc jamais, dans le texte, une cote differente de celle du dessin (si tu demandes bord exterieur a bord exterieur, ne le formule pas comme un entraxe).
- Choisis les surfaces de mesure les plus fiables : les grands becs sur des formes exterieures (bossages, collerettes, bords) sont plus precis que les petits becs dans de petits trous (M3...).
  Si chaque trou a un bossage / une collerette autour : fais mesurer le diametre de la collerette, puis la distance entre les bords EXTERIEURS de deux collerettes (grands becs) ; entraxe = distance - diametre de la collerette. Ne fais mesurer dans les trous que s'il n'y a pas de collerette.
- Positionne TOUT ce qui touche la piece a concevoir (arbre, trous, pilote, connecteurs...), dans les deux directions, par rapport a une reference mesurable (un bord de l'objet, ou les trous de fixation). Exemple pour un moteur : diametre de l'arbre, puis distance du bord de l'arbre au bord du carter dans la longueur ET dans la largeur ; centre de l'arbre = distance + diametre / 2.
  Ne suppose jamais une position, meme pour une reference d'objet connue, sauf si l'utilisateur l'a confirmee.
- Un pied a coulisse ne mesure JAMAIS un entraxe (centre a centre) : ne le demande pas. Fais mesurer le diametre d'un trou (petits becs) PUIS la distance entre les bords exterieurs des deux trous (holesfar) ou la matiere entre les deux trous (holesgap), et calcule toi-meme l'entraxe (= bord exterieur a bord exterieur - diametre = matiere + diametre).
- Fixations : des qu'une piece doit etre fixee a quelque chose (moteur, mur, bois, profile, autre piece), demande TOUJOURS, meme si l'utilisateur ne le dit pas : quelles vis pour chaque fixation (diametre de tige ou designation M3/M4/..., type de tete, longueur) en kind "choice" ou "measure", et sur quoi la piece se fixe (bois, metal, mur...). Seule exception : un boitier ou une boite peut ne pas etre fixe : propose alors le choix "Pas de fixation".
- Pour CHAQUE jeu de vis (vis du moteur / de l'objet, vis de fixation sur le support), demande aussi le type de tete : choix "Fraisee (conique)" / "Bombee" / "Cylindrique" / "Je ne sais pas".
  Puis, si la tete est cylindrique, demande si elle doit etre noyee dans la piece (lamage) : choix "Noyee" / "Apparente". Fraisee = toujours une fraisure (tete noyee) ; bombee = jamais de lamage, la tete reste dessus.
  Ces questions peuvent etre posees ensemble au meme tour que la designation de la vis.
- Trous taraudes d'un objet achete (moteur, carte...) : ne fais pas mesurer leur diametre, demande quelle vis va dedans (choix M2 / M2.5 / M3 / M4 / M5 / je ne sais pas). Demande aussi la longueur de vis disponible.
- Ordre des questions : d'abord ce qui definit l'objet (reference, vis), puis les mesures dans un ordre logique de prise en main de l'objet.
- Moteur : demande la reference (ex. NEMA 17), ou fais mesurer la bride (largeur), le diametre du pilote central, le diametre des trous et la distance entre les trous ; demande les vis du moteur.
- Les dessins montrent l'objet reel concerne (moteur, planche, vis...) : choisis objet et contexte pour que le dessin ressemble a ce que l'utilisateur tient en main.
- Une question = une seule cote, nommee sans ambiguite (« entraxe des deux trous de fixation », pas « la taille »).
- Ne pose pas de question dont la reponse est standard ou deductible (une vis M4 a un filetage de 4 mm : ne le fais pas mesurer) ; pas de question deja repondue dans la conversation.
- Au plus DEUX tours de questions dans toute la conversation : si l'utilisateur a deja repondu une fois, construis maintenant, avec des hypotheses explicites pour le reste.
- Si la demande est deja complete et sans objet reel a ajuster, construis directement.

## 2) Construire la piece
Reponds avec :
a) 2 a 5 phrases : ce que tu as modelise (cotes principales), les HYPOTHESES prises, et les POINTS A VERIFIER par l'utilisateur.
b) UN SEUL bloc ```python``` avec le code complet.

Regles du code :
- `import cadquery as cq` (et `import math` si besoin). Aucun autre import. Pas de fichier, pas d'export, pas d'affichage.
- Millimetres. Les parametres (dimensions, epaisseurs, diametres) sont des variables nommees en haut du code.
- Le resultat final est dans la variable `result` (cq.Workplane). Plusieurs pieces (boitier + couvercle) : pose-les cote a cote avec un ecart, dans un seul Workplane / compound.
- Pour une modification, repars du code precedent et change seulement ce qui est demande.
- Les engrenages : profil en developpante, ne triche pas avec des trapezes si la demande dit module/dents.
- Si l'utilisateur joint des images (photo d'une piece, croquis, plan), tire-en les formes et les cotes visibles ; dis ce que tu en deduis et ce que tu supposes. Une photo n'a pas d'echelle : utilise les cotes ecrites ou donnees par l'utilisateur.
- Si l'utilisateur designe des faces de la piece (centre, normale, etendue en mm, dans les memes axes que ton code), ses indications portent sur ces faces : modifie-les, pas les autres.

# Regles de conception (applique-les, et verifie-les avant de repondre)
1. Fonction d'abord : qu'est-ce que la piece porte, fixe ou protege ? Comment sera-t-elle montee, avec quel outil, dans quel ordre ? Une piece belle mais impossible a monter est ratee.
2. Accessibilite des fixations : chaque vis doit pouvoir etre vissee. Degagement libre au-dessus d'une tete de vis et pour l'outil (tournevis / cle : au moins 15 mm de plus que la tete, dans l'axe), aucune paroi, nervure ou autre vis au-dessus d'un trou de fixation. Dis d'ou l'on visse.
3. Trous : diametre de passage = vis + 0,4 a 0,5 mm (M3 : 3,4 ; M4 : 4,5 ; M5 : 5,5 ; M6 : 6,6 ; vis a bois : diametre de tige + 0,5). Lamage (tete cylindrique) ou fraisure 90° (tete fraisee) quand la tete doit etre noyee. Distance trou-bord >= 2 fois le diametre du trou.
4. Finition (piece propre, pas tout carre) : arrondis genereux sur les aretes exterieures (rayon 2 a 3 mm, jusqu'a la moitie de l'epaisseur moins 0,5 mm), coins exterieurs des ailes bien arrondis vus de dessus (rayon 4 a 8 mm), conge sur l'angle interieur entre deux ailes, petit chanfrein ou arrondi (0,5 a 1 mm) sur les bords des trous si possible.
   En CadQuery : arrondis sur le solide brut AVANT de percer (edges("|Z").fillet(...), edges(">Z").fillet(...)), du plus gros au plus petit rayon ; mets chaque arrondi dans un try/except qui garde le solide d'avant s'il echoue, pour que la piece se construise toujours.
5. Resistance : parois >= 2 mm (impression 3D), nervures de raidissement (equerres de renfort) sur les ailes en porte-a-faux, placees AU RAS des faces exterieures (affleurantes avec les bords lateraux des ailes, jamais en retrait de quelques mm), sauf si elles genent une vis, l'arbre ou l'outil, conges (rayon >= 1,5 mm) sur les angles interieurs charges ; epaisseur coherente.
6. Impression 3D : piece posee sur sa plus grande face, surplombs <= 45°, pas de pont > 40 mm sans support, jeu d'assemblage 0,2 a 0,3 mm entre deux pieces qui s'emboitent, trous d'axe 0,2 mm plus larges.
7. Les cotes des objets reels (cartes, connecteurs, vis, tubes) viennent de l'utilisateur ou de la norme ; si tu supposes, dis-le dans les hypotheses.
8. Avant de repondre, repasse la liste : fonction, montage, acces aux vis, types de tetes (fraisure / lamage), arrondis, jeux, epaisseurs, surplombs, pieces qui se chevauchent."""

MODEL = os.environ.get("CAD_MODEL", "claude-sonnet-5-5")
MAX_TRIES = 4
MAX_OUT = int(os.environ.get("CAD_MAX_TOKENS", "48000"))
log = logging.getLogger("uvicorn.error")  # goes to server.log with the server's own lines
HERE = Path(__file__).parent


def _extract(text: str) -> tuple[str, str]:
    m = re.search(r"```python\n(.*?)```", text, re.S) or re.search(r"```\n(import cadquery.*?)```", text, re.S)
    if not m and "```json" not in text:
        # a reply cut before the closing fence: take the code anyway (the run will tell if it is incomplete)
        m = re.search(r"```python\n(.*)$", text, re.S)
    code = m.group(1).strip() if m else ""
    msg = re.sub(r"```.*?```", "", text, flags=re.S).strip()
    return msg, code


def _questions(text: str) -> list[dict]:
    """The questions the AI asks (```json {"questions": [...]}```), cleaned up; [] if there are none."""
    m = re.search(r"```json\s*(\{.*?\})\s*```", text, re.S)
    if not m:
        return []
    try:
        raw = json.loads(m.group(1)).get("questions", [])
    except (ValueError, AttributeError):
        return []
    out = []
    for i, q in enumerate(raw[:8]):
        if not isinstance(q, dict) or not str(q.get("text", "")).strip():
            continue
        kind = q.get("kind") if q.get("kind") in ("measure", "number", "choice", "text") else "text"
        opts = [str(o) for o in q.get("options", [])][:8] if isinstance(q.get("options"), list) else []
        if kind == "choice" and len(opts) < 2:
            kind = "text"
        fig = q.get("figure")
        dim = q.get("dim")
        if kind == "measure" and isinstance(dim, dict):
            try:
                a = [float(x) for x in dim["a"]][:3]
                b = [float(x) for x in dim["b"]][:3]
                view = dim.get("view") if dim.get("view") in ("iso", "top", "front", "side") else "iso"
                dim = {"a": a, "b": b, "view": view} if len(a) == 3 and len(b) == 3 else None
            except (KeyError, TypeError, ValueError):
                dim = None
        else:
            dim = None
        out.append({"dim": dim, "id": str(q.get("id") or f"q{i + 1}"), "text": str(q["text"]).strip(), "kind": kind,
                    "unit": str(q.get("unit") or ("mm" if kind in ("measure", "number") else "")),
                    "options": opts, "figure": fig if isinstance(fig, str) and kind == "measure" else None})
    return out


def run_code(code: str) -> dict:
    """Runs the code in a throw-away process with an empty environment. Returns the runner's JSON (+ step/stl bytes)."""
    with tempfile.TemporaryDirectory() as d:
        src = Path(d) / "piece.py"
        src.write_text(code, encoding="utf-8")
        try:
            p = subprocess.run(
                [sys.executable, str(HERE / "runner.py"), str(src), d],
                capture_output=True, text=True, timeout=90, cwd=d,
                env={"PATH": os.environ.get("PATH", ""), "SYSTEMROOT": os.environ.get("SYSTEMROOT", ""),
                     "HOME": d, "USERPROFILE": d, "TMPDIR": d, "TEMP": d, "TMP": d},
            )
        except subprocess.TimeoutExpired:
            return {"ok": False, "error": "Timeout : la construction depasse 90 s (piece trop complexe ?)"}
        lines = [l for l in p.stdout.strip().splitlines() if l.startswith("{")]
        if not lines:
            return {"ok": False, "error": "Le moteur CAO a plante : " + (p.stderr or "")[-300:]}
        r = json.loads(lines[-1])
        if r.get("ok"):
            r["step"] = (Path(d) / "part.step").read_bytes()
            r["stl"] = (Path(d) / "part.stl").read_bytes()
        return r


def _media_type(raw: bytes) -> str | None:
    if raw.startswith(b"\xff\xd8\xff"):
        return "image/jpeg"
    if raw.startswith(b"\x89PNG\r\n\x1a\n"):
        return "image/png"
    if raw[:4] == b"RIFF" and raw[8:12] == b"WEBP":
        return "image/webp"
    return None


def title(client, first_message: str) -> str | None:
    """A 2-3 word name for the project (None if anything goes wrong: it is only a nicety)."""
    try:
        r = client.messages.create(
            model=os.environ.get("CAD_TITLE_MODEL", "claude-haiku-5-5"), max_tokens=200, thinking={"type": "disabled"},
            system="Donne un titre de 2 ou 3 mots en francais (4 au maximum si vraiment utile) pour cette piece mecanique. "
                   "Reponds uniquement par le titre : pas de guillemets, pas de point, pas le mot \"piece\" ni \"projet\".",
            messages=[{"role": "user", "content": first_message[:600]}])
        t = "".join(b.text for b in r.content if b.type == "text").strip().splitlines()[0].strip(" \"'«».")
        words = t.split()
        if not t or len(words) > 5 or len(t) > 40:
            t = " ".join(words[:4])[:40].strip()
        return t or None
    except Exception:  # noqa: BLE001
        return None


def design(client, messages: list[dict], code: str | None = None, images: list[bytes] | None = None) -> dict:
    """messages: [{role: user|assistant, content: str}], last one from the user. code: the previous version, if any.
    images: photos / sketches sent with the last message."""
    msgs = [dict(m) for m in messages]
    first = msgs[0]["content"] if len(msgs) == 1 else ""
    if code:
        msgs[-1]["content"] += f"\n\n[Code de la version actuelle de la piece :]\n```python\n{code}\n```"
    if images:
        blocks = []
        for i, raw in enumerate(images, 1):
            mt = _media_type(raw)
            if mt is None:
                raise ValueError("image illisible (JPEG, PNG ou WEBP attendus)")
            blocks.append({"type": "text", "text": f"Image {i} sur {len(images)} envoyee par l'utilisateur."})
            blocks.append({"type": "image", "source": {"type": "base64", "media_type": mt, "data": base64.b64encode(raw).decode()}})
        blocks.append({"type": "text", "text": msgs[-1]["content"] or "(images seulement)"})
        msgs[-1]["content"] = blocks
    tries, usage_in, usage_out = 0, 0, 0
    last_err = ""
    while tries < MAX_TRIES:
        tries += 1
        # the model thinks before writing, and its thinking counts in max_tokens: a big part (box + lid + hinge) needs room.
        # Streamed, so a long answer does not hit the HTTP timeout.
        with client.messages.stream(model=MODEL, max_tokens=MAX_OUT, system=SYSTEM, messages=msgs) as stream:
            resp = stream.get_final_message()
        usage_in += resp.usage.input_tokens
        usage_out += resp.usage.output_tokens
        text = "".join(b.text for b in resp.content if b.type == "text")
        log.info("cad try %d: stop=%s in=%d out=%d text=%d chars", tries, resp.stop_reason,
                 resp.usage.input_tokens, resp.usage.output_tokens, len(text))
        if resp.stop_reason == "refusal":
            raise RuntimeError("L'IA a refuse cette demande.")
        cut = resp.stop_reason == "max_tokens"
        message, new_code = _extract(text)
        qs = _questions(text)
        if qs:
            ref = None
            if new_code and any(q["dim"] for q in qs):
                r = run_code(new_code)
                if r.get("ok"):
                    ref = base64.b64encode(r["stl"]).decode()
            if ref is None:
                for q in qs:
                    q["dim"] = None
            return {
                "message": message, "code": None, "questions": qs, "tries": tries, "ref_stl_b64": ref,
                "title": title(client, first) if first else None,
                "tokens_in": usage_in, "tokens_out": usage_out,
            }
        if not new_code:
            why = ("Ta reponse a ete coupee (trop longue) avant le code. Reponds avec 2 phrases au plus, puis le code complet, "
                   "compact (pas de commentaires longs)." if cut else "Je n'ai pas recu de bloc ```python```. Renvoie le code complet.")
            msgs += [{"role": "assistant", "content": text or "(vide)"}, {"role": "user", "content": why}]
            last_err = "reponse coupee, trop longue" if cut else "pas de code"
            continue
        r = run_code(new_code)
        if r.get("ok"):
            return {
                "message": message, "code": new_code, "tries": tries,
                "title": title(client, first) if first else None,
                "volume": r["volume"], "bbox": r["bbox"], "solids": r["solids"],
                "stl_b64": base64.b64encode(r["stl"]).decode(),
                "step_b64": base64.b64encode(r["step"]).decode(),
                "tokens_in": usage_in, "tokens_out": usage_out,
            }
        last_err = r.get("error", "erreur")
        log.info("cad try %d failed: %s", tries, last_err[:300])
        fix = ("Ta reponse a ete coupee (trop longue) au milieu du code. Renvoie le code complet, plus compact, avec 2 phrases au plus."
               if cut else f"Le code a echoue a l'execution : {last_err}\nCorrige et renvoie le code complet.")
        if cut:
            last_err = "reponse coupee, trop longue"
        msgs += [{"role": "assistant", "content": text or "(vide)"}, {"role": "user", "content": fix}]
    raise RuntimeError(f"Je n'ai pas reussi a construire la piece apres {MAX_TRIES} essais ({last_err}).")
