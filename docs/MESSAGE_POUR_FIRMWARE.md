# Message a donner a la session Claude du firmware (depot `esp32p4-mipi-test`)

> Copie tout ce qui suit dans la session firmware.

---

Bonjour. L'application mobile du Caliper (depot `caliper-app`, Flutter) a besoin d'une **mesure guidee** : le telephone dit au Caliper quelle cote
l'utilisateur doit mesurer, le Caliper s'occupe de la remise a zero et de la capture avec le **bouton principal**, puis renvoie la valeur.
Premier usage : une fonction « Trouver un roulement a billes » (mesurer A = alesage, B = diametre exterieur, C = largeur). Cela remplace la section
« Planned » de `docs/BLE_PROTOCOL.md` (meme idee, un peu plus complete). Merci de l'implementer, puis de mettre a jour `BLE_PROTOCOL.md`
(version v2) et le journal `docs/PROTOCOL_CHANGES.md`. Tant que ce n'est pas fait, l'application reste utilisable : elle detecte l'absence de la
caracteristique Capture et propose un bouton de capture a l'ecran.

## 1. Nouvelles commandes (caracteristique Command, byte 0 = opcode, toutes <= 20 octets)

| Opcode | Octets | Role |
|---|---|---|
| `0x12` | `0x12 <titre ASCII, 0..16 octets>` | **Contexte** : titre affiche sur les ecrans de mesure guidee (ex. `Roulement a billes`). Titre vide = on l'efface. Envoye avant la premiere demande. |
| `0x10` | `0x10 <flags> <etape> <total> <etiquette ASCII, 1..3 octets>` | **Demande de mesure** de la cote `<etiquette>` (ex. `A`, `B`, `C`). `flags` bit0 = faire d'abord une remise a zero. `etape` (1..) et `total` servent a afficher « 2/3 ». |
| `0x11` | `0x11` | **Annuler / fin de session** : le Caliper revient a son ecran normal. |

Les commandes 1, 2, 3 existantes ne changent pas. Un opcode inconnu reste ignore (bip).

## 2. Comportement attendu du Caliper apres `0x10`

1. Si `flags` bit0 = 1 : ecran `<titre>` + « Fermez le pied » + « Bouton principal = zero ». Au premier appui du **bouton principal** : remise a zero
   (comme l'opcode 1), bip court, notification Capture de type 0 (voir plus bas), puis etape 2.
   Si bit0 = 0 : on saute directement a l'etape 2 (le zero est deja fait).
2. Ecran `<titre>` + « Mesurez <etiquette> (etape/total) » + la valeur en direct (comme d'habitude). Le **bouton principal ne remet plus a zero** :
   il **capture**. Au premier appui : bip, notification Capture de type 1 avec la valeur, puis un ecran de confirmation (« <etiquette> = 20.02 mm », ~1 s).
3. Le Caliper attend ensuite une nouvelle commande `0x10` (etape suivante), ou `0x11`. Sans nouvelle commande apres 10 s, il peut afficher
   « En attente de l'application » ; il ne revient a l'ecran normal que sur `0x11` ou a la deconnexion BLE.
4. Si l'utilisateur annule sur le Caliper (a vous de choisir le geste, par exemple appui long du second bouton) : notification Capture de type 2.
5. Une nouvelle commande `0x10` remplace la demande en cours. La deconnexion BLE annule la session.

## 3. Nouvelle caracteristique Capture (service Caliper, notify)

UUID `7f3b0004-9c2e-4a52-8f1e-5b1c0a7d11e0`, propriete **notify** (+ read facultatif), little-endian :

| Octets | Type | Sens |
|---|---|---|
| 0 | uint8 | type : `0` = zero effectue, `1` = valeur capturee, `2` = annule sur le Caliper |
| 1..4 | int32 | position en 1/100 mm au moment de l'appui (0 pour les types 0 et 2) |
| 5 | uint8 | longueur de l'etiquette (0..3) |
| 6.. | ASCII | etiquette de la demande (vide pour le type 0 si pas d'etiquette) |

Total : 6 a 9 octets. La valeur est **toujours en 1/100 mm**, meme si l'ecran du Caliper est en pouces.

## 4. Pour tester sans l'application
Avec nRF Connect : abonnez-vous a Capture, ecrivez dans Command `12 52 6F 75 6C 65 6D 65 6E 74` (titre « Roulement »), puis `10 01 01 03 41`
(zero d'abord, etape 1/3, etiquette `A`). Appuyez sur le bouton principal : une notification `00 00 00 00 00 01 41` (zero fait) doit arriver ;
appuyez de nouveau : `01 <valeur int32> 01 41` (capture).

## 5. Identite du Caliper : nom Bluetooth et version (demande de l'application)

L'application affiche, en haut a droite de chaque ecran, une pastille de connexion : point vert si connecte, nom du Caliper, batterie.
Un appui ouvre une fiche avec son identite. Il peut y avoir plusieurs pieds a coulisse differents (par exemple « Linea Mesure 150 »),
donc le nom doit venir du firmware. Rien ne casse si ce n'est pas fait : l'application affiche « non communique ».

* **Nom Bluetooth annonce** : le rendre configurable, par exemple `Linea Mesure 150` (au lieu de `Caliper`). Il peut rester dans la reponse
  de scan (le paquet d'annonce est court). L'application trouve le Caliper par l'UUID du service `7f3b0001-...`, pas par le nom : changer
  le nom ne la gene pas.
* **Service standard Device Information `0x180A`** (lecture seule, texte UTF-8) :

| Caracteristique | UUID | Contenu conseille |
|---|---|---|
| Manufacturer Name String | `0x2A29` | `Linea` |
| Model Number String | `0x2A24` | `Mesure 150` |
| Firmware Revision String | `0x2A26` | la version du firmware, par exemple `1.2.0` |
| Hardware Revision String | `0x2A27` | facultatif, par exemple `A` |

* La batterie est deja envoyee (octet 5 de Measure et service standard `0x180F`) : rien a changer.
* Plus tard : mise a jour du firmware depuis le telephone. Ce sera une autre demande ; pensez seulement a ce que la version soit lisible.
