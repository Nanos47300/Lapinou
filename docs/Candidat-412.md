# Lapinou V4.12 — validation avant publication

Extraire l'archive dans un dossier court. Depuis PowerShell, dans ce dossier, lancer la validation sans installer ni modifier la passerelle.

    .\Valider-412.ps1 -Simulation
    .\Valider-412.ps1
    .\Valider-412.ps1 -Heures 8

La simulation emploie Git et les points de reprise réels, avec des réponses de modèle et des tests simulés. Le deuxième essai exige Python 3.12, Git, Ollama sur 127.0.0.1:11434 avec qwen2.5-coder:7b et Ubuntu sous WSL avec Bubblewrap. Il crée un dépôt jetable, interrompt le traitement entre deux tâches puis reprend depuis le disque. Les fichiers générés sont testés uniquement sous Bubblewrap. Aucune écriture GitHub. Le journal Test-412-*.log se trouve à côté du script. Le test s'arrête à la première anomalie.

Huit heures est une proposition pour un essai de nuit. Chaque cycle se termine avant la vérification de la durée. Contrôler le journal, la durée, le nombre de cycles et le résultat validated_local. Cette interruption contrôlée dans le processus ne reproduit pas une coupure électrique. Vérifier également un redémarrage réel sur un profil de test, la lenteur du modèle et la suite Windows 5.1 avant publication.

## Installation et mise en service

Le paramètre -CheckOnly de Lapinou-V4.12-Installation.ps1 vérifie le contenu sans installer. Sans ce paramètre, le script met à jour l'interface et dépose le moteur dans le dossier utilisateur Lapinou\Moteur\Versions, à côté des versions précédentes. Les fichiers de configuration, les missions et la tâche planifiée restent en place. Une version en conflit bloque l'installation.

La passerelle active conserve son chemin. Après validation, prévoir une bascule à vide avec sauvegarde de la tâche planifiée et vérification de son démarrage. Contrôler les anciennes missions en récupération avant de basculer, car un changement de moteur peut déclencher leur reprise. Le mode décomposé exige LAPINOU_DECOMPOSED_EXECUTION=1 dans l'environnement du nouveau processus. Les missions existantes conservent leur mode enregistré. La livraison consolidée distante est désactivée. Le mode classique conserve ses autorisations antérieures.

La vérification des empreintes internes contrôle la cohérence du paquet. Pour la version publiée, contrôler aussi sa provenance GitHub avant exécution.
