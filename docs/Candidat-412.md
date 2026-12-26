# Lapinou V4.12.1 — validation avant publication

Extraire l'archive dans un dossier court. Depuis PowerShell, dans ce dossier, lancer la validation sans installer ni modifier la passerelle.

    .\Valider-412.ps1 -Simulation
    .\Valider-412.ps1
    .\Valider-412.ps1 -Heures 8

La simulation emploie Git et les points de reprise réels, avec des réponses de modèle et des tests simulés. Le deuxième essai exige Python 3.12, Git, Ollama sur 127.0.0.1:11434 avec qwen2.5-coder:7b et Ubuntu sous WSL avec Bubblewrap. Il crée un dépôt jetable, interrompt le traitement entre deux tâches puis reprend depuis le disque. Les fichiers générés sont testés uniquement sous Bubblewrap. Aucune écriture GitHub. Le journal Test-412-*.log se trouve à côté du script. Le test s'arrête à la première anomalie.

Huit heures est une proposition pour un essai de nuit. Chaque cycle se termine avant la vérification de la durée. Contrôler le journal, la durée, le nombre de cycles et le résultat validated_local. Cette interruption contrôlée dans le processus ne reproduit pas une coupure électrique. Vérifier également un redémarrage réel sur un profil de test, la lenteur du modèle et la suite Windows 5.1 avant publication.

## Installation et mise en service

Dans la version 4.12, ouvrir **Mise à jour Lapinou → Centre de mises à jour → Rechercher / installer**. Confirmer le téléchargement de la version 4.12.1, puis son installation. Le centre vérifie l'empreinte et la provenance GitHub avant de lancer l'installateur. Le paramètre -CheckOnly de Lapinou-V4.12.1-Installation.ps1 vérifie le contenu sans installer.

L'installateur dépose le nouveau moteur à côté du précédent. Pour la passerelle 4.12 gérée, il vérifie le lanceur local, sauvegarde la tâche planifiée et attend une période d'inactivité. Il bascule le moteur après redémarrage de l'interface, puis vérifie le premier cycle avant de permettre la réception des missions. Une mission active ou un rapport en attente empêche la bascule. En cas d'échec du premier cycle, il rétablit l'action précédente et demande le redémarrage de la passerelle. Les missions en pause restent en pause. L'installation ne crée pas de tâche planifiée et n'active aucune autorisation de livraison supplémentaire.

Le bandeau présente l'activité en cours chaque seconde. Cliquer sur un agent ouvre le suivi détaillé. **Historique** affiche les 300 derniers événements locaux depuis l'installation, avec les horaires en heure locale. Une fin inconnue indique une interruption sans heure de fin confirmée. La progression compte les tâches terminées. Les audits et les tests globaux peuvent continuer après la dernière tâche.

La vérification des empreintes internes contrôle la cohérence du paquet. Pour la version publiée, contrôler aussi sa provenance GitHub avant exécution.
