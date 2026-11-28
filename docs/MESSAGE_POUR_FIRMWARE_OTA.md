# Message a donner a la session Claude du firmware (depot `esp32p4-mipi-test`) : mise a jour par Bluetooth (OTA)

> Copie tout ce qui suit dans la session firmware. Cote application, tout est fait et teste (`lib/ble/ota.dart`, `test/ota_test.dart`
> contient un faux Caliper qui suit exactement ce protocole). Il reste a faire le cote Caliper.

## Le but
Lucas veut pouvoir **mettre a jour le firmware du Caliper depuis l'application**, par Bluetooth, sans cable, quand il le decide :
il choisit le fichier `.bin` de l'application (celui que produit `idf.py build`, par exemple `build/<projet>.bin`) sur le telephone,
l'application l'envoie, le Caliper le verifie, redemarre dessus.

**Regle absolue : on ne doit jamais pouvoir « briquer » le Caliper.** Si le transfert est coupe, si le fichier est mauvais, si la batterie
tombe, il doit redemarrer sur l'ancien firmware.

## Ce qu'il faut changer cote firmware

### 1. Table des partitions (aujourd'hui il n'y a que `factory`)
`partitions.csv` ne contient que `nvs`, `phy_init` et une partition `factory` de 6 Mo : **aucune mise a jour OTA n'est possible**.
Il faut passer a deux partitions d'application + `otadata` (a adapter a la taille reelle de la flash et du `.bin`, le `.bin` actuel doit
tenir dans chaque partition) :

```
# Name,    Type, SubType, Offset,   Size
nvs,       data, nvs,     0x9000,   0x6000
otadata,   data, ota,     ,         0x2000
phy_init,  data, phy,     ,         0x1000
ota_0,     app,  ota_0,   0x20000,  0x300000
ota_1,     app,  ota_1,   ,         0x300000
```
(activer `CONFIG_BOOTLOADER_APP_ROLLBACK_ENABLE=y` : voir « retour arriere » plus bas). **Cette premiere version, avec les partitions OTA,
devra etre flashee une fois par USB** ; ensuite toutes les mises a jour passent par l'application. Dis a Lucas que c'est necessaire et
qu'il doit refaire un flash complet (pas seulement l'application).

### 2. Le chemin des octets : telephone -> ESP8684 (C2) -> ESP32-P4
Le Bluetooth est sur l'ESP8684 (`c2_blink/main/blink.c`, NimBLE), l'application a mettre a jour est celle de l'**ESP32-P4**. Les octets
doivent donc traverser la liaison serie C2 <-> P4 (comme `$CMDX` aujourd'hui). A toi de choisir la forme (lignes `$OTA ...` en
hexadecimal ou en base64 comme les autres messages, ou un mode binaire sur l'UART pendant la mise a jour). Contraintes :
* **debit** : l'image fait quelques centaines de Ko a 1,5 Mo. Un `$OTA <hex>` par paquet de 240 octets double la taille ; si la liaison est
  lente, passe a un mode binaire avec controle de flux ou augmente le debit de l'UART pendant la mise a jour.
* Ne pas bloquer la tache BLE ni la tache LVGL : ecris en flash dans une tache a part, avec une file d'attente.
* Le C2 (ESP8684) n'est pas mis a jour par cette fonction (il est flashe par le P4 aujourd'hui) ; une mise a jour du C2 serait une autre demande.

### 3. Nouveau protocole (service existant `7f3b0001-9c2e-4a52-8f1e-5b1c0a7d11e0`)
Deux nouvelles caracteristiques :

| Caracteristique | UUID | Proprietes |
|---|---|---|
| **OTA Control** | `7f3b0005-9c2e-4a52-8f1e-5b1c0a7d11e0` | write (avec reponse) + notify |
| **OTA Data** | `7f3b0006-9c2e-4a52-8f1e-5b1c0a7d11e0` | write without response |

Si ces deux caracteristiques sont presentes, l'application affiche le bouton « Mettre a jour le firmware » (sinon elle explique qu'il faut
un premier flash USB).

**Tout est en little endian.**

#### Commandes du telephone sur OTA Control
| Octets | Sens |
|---|---|
| `0x20 <size u32> <crc32 u32> <chunk u16>` | **BEGIN** : taille totale de l'image, CRC-32 (zlib / Ethernet, polynome 0xEDB88320, init et xor final 0xFFFFFFFF) de toute l'image, nombre d'octets d'image par paquet de donnees (`chunk`, au plus 240) |
| `0x21` | **END** : tout est envoye, verifie et active |
| `0x22` | **ABORT** : le telephone abandonne |

#### Notifications du Caliper sur OTA Control
| Octets | Sens |
|---|---|
| `0x90 0x00 <window u8>` | BEGIN accepte. `window` = nombre de paquets que le telephone peut envoyer avant d'attendre un accuse (par exemple 8) |
| `0x91 <code u8>` | refus ou echec (codes plus bas). La mise a jour est abandonnee |
| `0x92 0x00` | END accepte : image complete et valide, le Caliper redemarre dessus (apres ~1 s) |
| `0x93` | abandon pris en compte |
| `0x94 <next u16>` | **accuse** : tous les paquets avant `next` sont ecrits |
| `0x95 <expected u16>` | **NAK** : un paquet a ete perdu, reprendre a partir de `expected` |

Codes d'erreur de `0x91` : `1` pas pret / deja en cours, `2` image trop grosse pour la partition, `3` batterie trop faible, `4` echec d'ecriture
flash, `5` somme de controle (CRC) differente, `6` image invalide, `7` Caliper occupe (mesure guidee en cours), `8` plus rien recu (delai depasse).

#### Donnees sur OTA Data
Chaque ecriture : `<seq u16>` puis jusqu'a `chunk` octets d'image. `seq` commence a 0 et augmente de 1 a chaque paquet (le paquet `seq`
contient les octets `seq * chunk` a `seq * chunk + chunk - 1`, le dernier peut etre plus court). L'image fait donc moins de 65 535 paquets.

#### Deroulement
1. Le telephone envoie **BEGIN**. Le Caliper controle : pas de mesure guidee en cours (`7`), batterie >= 30 % ou en charge (`3`), taille <= partition
   (`2`). Il efface la partition OTA suivante (`esp_ota_begin`, **cela peut prendre quelques secondes** : repond `0x90` des que c'est pret) et
   repond `0x90 0x00 <window>`.
2. Le telephone envoie des paquets Data. Le Caliper attend `seq == expected` :
   * dans l'ordre : ecrit (`esp_ota_write`), `expected++`, et envoie **un accuse `0x94 <expected>` tous les `window` paquets recus dans l'ordre
     (le compte repart a zero apres chaque accuse et chaque NAK) et apres le tout dernier paquet** ;
   * hors ordre (paquet perdu) : ignore le paquet et envoie **un seul** `0x95 <expected>` (pas un par paquet), jusqu'a ce que le bon paquet
     arrive. Le telephone reprend alors a `expected`.
   * rien recu depuis 5 s : abandonne, `0x91 8`, efface l'etat.
3. Le telephone envoie **END**. Le Caliper : verifie que tous les octets sont la, calcule le CRC-32 de ce qu'il a ecrit et le compare a celui du BEGIN
   (`5`), appelle `esp_ota_end` (verifie l'image : `6` si invalide), `esp_ota_set_boot_partition`, repond `0x92 0x00`, **puis seulement
   redemarre** (laisser ~1 s pour que la notification parte).
4. ABORT a n'importe quel moment : on oublie tout, `0x93`, on reste sur le firmware actuel.
5. Perte de la liaison Bluetooth en cours de route : abandonner la mise a jour et rester sur le firmware actuel (la partition en cours d'ecriture n'est
   pas active tant que END n'a pas reussi).

### 4. Retour arriere si le nouveau firmware ne demarre pas
Avec `CONFIG_BOOTLOADER_APP_ROLLBACK_ENABLE`, le nouveau firmware demarre en etat « a verifier » : il doit appeler
`esp_ota_mark_app_valid_cancel_rollback()` une fois qu'il a **vraiment** demarre correctement (ecran, encodeur, liaison C2 en route, par exemple ~5 s apres
le demarrage). S'il plante avant, au redemarrage suivant le bootloader revient tout seul a l'ancienne version.

### 5. Ecran du Caliper pendant la mise a jour
* Pendant le transfert : un ecran simple « Mise a jour » avec une barre de progression (la meme logique que l'ecran de mesure guidee `app_guided.c`),
  ne pas s'eteindre tout seul (`sleep_activity()` regulierement), boutons ignores sauf eventuellement un appui long pour annuler.
* Interdire l'extinction automatique et le mode veille pendant la mise a jour. Si l'utilisateur coupe l'alimentation volontairement : abandon propre
  au redemarrage (l'ancien firmware est toujours la).
* Apres redemarrage : un court message « Mis a jour : version x.y.z ».

### 6. La version doit etre lisible (deja demande dans `MESSAGE_POUR_FIRMWARE.md`, section 5)
L'application affiche la version actuelle (Device Information `0x2A26`) avant la mise a jour et apres. Mets une vraie version lisible (par
exemple `esp_app_get_description()->version`, donc `PROJECT_VER` dans `CMakeLists.txt`) et incremente-la a chaque build que Lucas veut pouvoir
distinguer.

## A rendre a la fin
* Mettre a jour `docs/BLE_PROTOCOL.md` (version v3, nouvelles caracteristiques et messages ci-dessus) et marquer la demande comme faite dans
  `docs/PROTOCOL_CHANGES.md` (entree « Mise a jour du firmware par Bluetooth (OTA) »).
* Dire a Lucas : (1) qu'il faut un flash complet par USB une fois, (2) ou trouver le `.bin` a envoyer apres chaque `idf.py build`
  (le fichier de l'application, **pas** `bootloader.bin` ni `partition-table.bin`), (3) le debit mesure (Ko/s) et le temps pour une image.

## Tests a faire
1. Mise a jour normale (la version change, le Caliper repart, la mesure fonctionne).
2. Couper le Bluetooth du telephone au milieu : le Caliper reste sur l'ancienne version et accepte une nouvelle tentative.
3. Envoyer un fichier qui n'est pas un firmware (l'application le refuse deja ; verifie aussi cote Caliper avec un `.bin` tronque : code `5` ou `6`).
4. Batterie a moins de 30 % hors charge : refus code `3`.
5. Un firmware volontairement casse (plante au demarrage) : retour automatique a l'ancienne version.
