# Premier message a coller dans la session Claude de l'application

> Copie le texte ci-dessous dans une nouvelle session Claude (Claude Code, ouvert dans le dossier de ce depot).

---

Tu travailles sur **l'application mobile du Caliper** (Flutter, Android et iPhone), dans ce depot. Lis d'abord `CLAUDE.md`, puis
`docs/BLE_PROTOCOL.md` et `docs/ROADMAP.md`. Une autre session Claude s'occupe en parallele du firmware du pied a coulisse (autre depot) :
le protocole Bluetooth est notre contrat, tu ne le modifies pas sans passer par `docs/PROTOCOL_CHANGES.md` et sans me prevenir.

Commence par :
1. Installer / verifier Flutter (`flutter doctor`), lancer `tool/setup.ps1`, puis `flutter analyze` et `flutter test`. Le code existant n'a jamais
   ete compile : corrige ce qui sort, sans changer le comportement voulu.
2. Me montrer l'application en mode demo, puis connectee a un vrai Caliper (il s'appelle « Caliper », allume-le d'abord).
3. Me proposer un plan court pour la fonction suivante de `docs/ROADMAP.md`, et attendre mon accord.

Rappels : reponds-moi en francais, interface en francais, un commit par fonctionnalite, jamais de cle d'API dans le depot.
