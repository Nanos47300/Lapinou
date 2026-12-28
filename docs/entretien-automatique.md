# Entretien automatique de Lapinou (candidat)

## Portee

Lorsqu'un installateur met a jour **une passerelle deja geree** et que le
premier cycle du nouveau moteur a reussi, l'installateur peut lancer
`Invoke-LapinouRetention` (code dans `build/Entretien.ps1`).

La procedure refuse de ranger quoi que ce soit si l'une des preuves
requises manque : tache Windows `Lapinou-Passerelle` en etat `Running`,
chemins exacts du lanceur et du moteur, marqueur d'activation, statut
`waiting` recent, integrite SHA-256 des modules des deux moteurs,
ainsi que la configuration XML de retour arriere de la bascule actuelle.

## Conservation

- Deux moteurs : celui qui tourne et celui de l'ancienne passerelle.
- Deux bascules : le lanceur actif et son predecesseur.
- Les **trois plus recentes** sauvegardes d'installation `Valide-...`
  dont le manifeste et les empreintes des fichiers sont verifies.
- Les copies plus anciennes sont **deplacees**, jamais effacees,
  sous `Lapinou\Archives\Auto-...`.
- Les sauvegardes inconnues ou invalides restent a leur emplacement.
- Aucun acces aux missions, checkpoints, espaces de projet, messagerie,
  archives manuelles ou autres dossiers personnels.
- Aucun rangement sur nouvelle installation, en mode reparation,
  lors d'une installation hors ligne ou dans un environnement de test.

Le deplacement est protege par un retour en place en cas d'erreur.
Un rapport `Lapinou\entretien.json` expose le nombre de moteurs,
bascules et sauvegardes archives et le chemin de l'archive.
Menu « Mises a jour » : « Etat du rangement » et « Ouvrir les archives ».

## Validation

`tests/Entretien.ps1` monte une fausse installation dans un dossier
temporaire et verifie les refus avant activation, une mauvaise empreinte
sur le moteur de secours, la conservation de checkpoints, l'archivage
de quatre dossiers et l'idempotence. La CI Windows execute le test
sur les demandes de fusion. Aucune publication automatique.

**Important :** Les archives occupent toujours de l'espace disque.
Le nettoyage automatique ne supprime pas les archives existantes.
Verifier manuellement une sauvegarde et son historique avant de
decider d'une suppression definitive.
