# Demandes de changement du protocole

Journal en ajout seulement. La session « application » y ajoute ce dont elle a besoin ; l'utilisateur transmet a la session « firmware »,
qui l'implemente, puis met a jour `BLE_PROTOCOL.md` (et change la version) et marque la demande comme faite.

Format d'une entree :

```
## AAAA-MM-JJ - titre court
Demandeur : app
Besoin : ... (pourquoi)
Proposition : ... (octets exacts, UUID, sens du message)
Statut : demande | accepte | fait (version du protocole)
```

## 2026-11-28 - Mesure guidee (demande de mesure / mesure capturee)
Demandeur : firmware (propose d'avance, a confirmer par l'application)
Besoin : pour la fonction « photo vers DXF », le telephone doit pouvoir demander « mesurez la cote A » et recevoir la valeur quand l'utilisateur
confirme sur le Caliper.
Proposition : voir `BLE_PROTOCOL.md`, section « Planned » (commande 0x10 + etiquette, 0x11 annuler, caracteristique Capture en notify).
Statut : demande (rien d'implemente cote firmware)

## 2026-11-28 - Mesure guidee v2 (contexte + demande + Capture)
Demandeur : app
Besoin : fonction « Trouver un roulement » : le Caliper doit faire lui-meme la remise a zero, afficher la cote demandee (d, D, B) et le contexte
(« Roulement a billes »), et renvoyer la valeur quand l'utilisateur appuie sur le bouton principal (plus besoin de toucher l'ecran du telephone).
Proposition : remplace la section « Planned » de `BLE_PROTOCOL.md`. Commandes `0x12 <titre>` (contexte), `0x10 <flags> <etape> <total> <etiquette>`
(demande, flags bit0 = zero d'abord), `0x11` (annuler) ; caracteristique Capture `7f3b0004-...` en notify : `uint8 type (0 zero, 1 capture, 2 annule)`,
`int32 valeur 1/100 mm`, `uint8 longueur etiquette`, `etiquette`. Texte complet a donner au firmware : `docs/MESSAGE_POUR_FIRMWARE.md`.
Statut : demande (l'app est prete ; sans le firmware elle retombe sur un bouton de capture a l'ecran)

## 2026-11-28 - Identite du Caliper (nom Bluetooth + Device Information)
Demandeur : app
Besoin : afficher dans l'application quel pied a coulisse est connecte (plusieurs modeles possibles, par exemple « Linea Mesure 150 ») et sa version.
Proposition : nom Bluetooth configurable ; service standard Device Information `0x180A` avec `0x2A29` (fabricant), `0x2A24` (modele),
`0x2A26` (version du firmware), `0x2A27` (revision materielle, facultatif). Details : `docs/MESSAGE_POUR_FIRMWARE.md`, section 5.
Statut : demande (l'app affiche « non communique » tant que ce n'est pas fait)
