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
