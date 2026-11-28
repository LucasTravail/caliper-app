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
Statut : fait (nom `Linea mesure 150` et service Device Information `0x180A`, protocole v3)

## 2026-11-29 - Mise a jour du firmware par Bluetooth (OTA)
Demandeur : app
Besoin : mettre a jour le firmware du Caliper depuis le telephone, quand l'utilisateur le veut, sans cable.
Proposition (protocole v3) : caracteristiques `7f3b0005-...` (OTA Control, write + notify) et `7f3b0006-...` (OTA Data, write without response) ;
commandes BEGIN `0x20 <taille u32><crc32 u32><chunk u16>`, END `0x21`, ABORT `0x22` ; notifications `0x90` pret, `0x91` erreur, `0x92` termine,
`0x93` abandon, `0x94` accuse, `0x95` reprise ; donnees `<seq u16><octets>`. Demande aussi des partitions OTA (aujourd'hui seulement `factory`) et le
retour arriere automatique. Texte complet a donner au firmware : `docs/MESSAGE_POUR_FIRMWARE_OTA.md`.
Statut : fait (protocole v3, firmware 1.1.1). Voir `docs/BLE_PROTOCOL.md`, section « Firmware update over Bluetooth ». Teste de bout en bout depuis un PC.
