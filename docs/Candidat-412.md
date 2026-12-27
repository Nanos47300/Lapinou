# Lapinou V4.12.6 — validation avant publication

## Essai avant publication

La branche de validation Windows produit une archive candidate. Pour les vérifications locales, utiliser le kit de vérification distinct lorsqu’il est disponible. Extraire tous les fichiers, puis ouvrir **Verifier-Lapinou.cmd**. Le choix 1 simule le modèle et les tests. Le choix 2 sollicite le modèle local et Ubuntu. Le choix 3 répète cet essai pendant huit heures. Le lanceur exige le lanceur Python Windows py et Python 3.12. Garder la fenêtre ouverte. Le journal reste dans le dossier extrait. L’essai utilise un dépôt temporaire et ne consulte aucune boîte de missions active. Il ne valide pas les suites Node de CMR47.

## Distribution complète

Extraire l'archive dans un dossier court. Depuis PowerShell, dans ce dossier, lancer la validation sans installer ni modifier la passerelle.

    .\Valider-412.ps1 -Simulation
    .\Valider-412.ps1
    .\Valider-412.ps1 -Heures 8

La simulation emploie Git et les points de reprise réels, avec des réponses de modèle et des tests simulés. Le deuxième essai exige Python 3.12, Git, Ollama sur 127.0.0.1:11434 avec qwen2.5-coder:7b et Ubuntu sous WSL avec Bubblewrap. Il crée un dépôt jetable, interrompt le traitement entre deux tâches puis reprend depuis le disque. Les fichiers générés sont testés uniquement sous Bubblewrap. Aucune écriture GitHub. Le journal Test-412-*.log se trouve à côté du script. Le test s'arrête à la première anomalie.

Huit heures est une proposition pour un essai de nuit. Chaque cycle se termine avant la vérification de la durée. Contrôler le journal, la durée, le nombre de cycles et le résultat validated_local. Cette interruption contrôlée dans le processus ne reproduit pas une coupure électrique. Vérifier également un redémarrage réel sur un profil de test, la lenteur du modèle et la suite Windows 5.1 avant publication.

## Installation et mise en service

Après publication officielle, depuis une version 4.12 à 4.12.5 avec lanceur reconnu, ouvrir **Mise à jour Lapinou → Centre de mises à jour → Rechercher / installer**. Confirmer le téléchargement de la version 4.12.6, puis son installation. Le centre vérifie l'empreinte et la provenance GitHub avant de lancer l'installateur. Le paramètre -CheckOnly de Lapinou-V4.12.6-Installation.ps1 vérifie le contenu sans installer.

L'installateur dépose le nouveau moteur à côté du précédent. Pour une passerelle gérée et active, il vérifie le lanceur local, sauvegarde la tâche planifiée et attend une période d'inactivité. Il bascule le moteur après redémarrage de l'interface, puis vérifie le premier cycle avant de permettre la réception des missions. Une mission active ou un rapport en attente empêche la bascule. En cas d'échec du premier cycle, il rétablit l'action précédente et demande le redémarrage de la passerelle. Les missions en pause restent en pause. L'installation ne crée pas de tâche planifiée et n'active aucune autorisation de livraison supplémentaire.

Le bandeau présente l'activité en cours chaque seconde. Cliquer sur un agent ouvre le suivi détaillé. **Historique** affiche les 300 derniers événements locaux depuis l'installation, avec les horaires en heure locale. Une fin inconnue indique une interruption sans heure de fin confirmée. La progression compte les tâches terminées. Les audits et les tests globaux peuvent continuer après la dernière tâche.

La vérification des empreintes internes contrôle la cohérence du paquet. Pour la version publiée, contrôler aussi sa provenance GitHub avant exécution.

## Utilisation de la version candidate

La touche F8 et le bouton **Discuter avec Qwen** ouvrent la même fenêtre. Le modèle est choisi parmi les modèles GGUF locaux. La conversation reste en mémoire pendant la session. Le contexte reprend au maximum quatre échanges et 8 000 caractères. La commande **Effacer la conversation** permet de repartir de zéro. Les notes F9 enregistrées séparément restent disponibles.

Dans la surveillance, **Vérifier et reprendre** demande une reprise explicite à la passerelle. Une demande expire au bout de cinq minutes avant prise en charge. La passerelle doit être disponible. Les rapports existants, les tâches terminales en échec et les anciennes missions classiques exigent une revue. Une sauvegarde précède la reprise. Un verrou exclut le traitement simultané par l’ancien lanceur. Sa dernière trace enregistrée ne prouve pas qu’un agent travaille encore.

Le profil CMR47 est facultatif. Le confirmer dans la fenêtre de reprise crée le fichier local cmr47-node-v2.json dans le dossier Lapinou de LocalAppData. Pour le retirer, attendre la fin des travaux et retirer ce fichier. Les tests utilisent Node 22 ou 24 installé dans Ubuntu, ou l’archive Linux x64 officielle 24.24.0 déjà présente dans Outils/CMR47 après contrôle de son empreinte. Aucun téléchargement automatique. Seuls les fichiers nécessaires aux suites de permissions V2 sont montés en lecture seule sous Bubblewrap. Les quatre suites obligatoires doivent produire au moins 68 succès sans échec, annulation ni test ignoré. Les tests Python des autres projets restent indépendants.

## Correctif de planification en revue

La fenêtre Historique affiche la planification uniquement pendant l'appel au modèle. Une erreur de dépôt reste dans la vérification du projet. Les essais de planification sont numérotés de 1 à 3. En cas d'échec, l'historique affiche un motif prédéfini sans texte de la mission ni réponse brute du modèle.

Pour une nouvelle planification, le moteur demande un plan compact de 1 à 6 tâches avec un schéma JSON. Il enregistre chaque tentative avant l'appel. Après trois échecs, la mission reste en pause, sauf si le dernier diagnostic est `chain`. Dans ce cas, une seule tentative de secours demande 1 à 4 tâches regroupées, avec une justification pour chaque dépendance. La réservation est écrite avant l'appel ; un arrêt ou un nouvel échec impose une intervention. Le contrôle des cycles et des références inconnues est identique. Le contrôle des justifications est lexical : il ne prouve pas qu'une dépendance est utile. Le seuil général de cinq incidents reste applicable. Un plan déjà enregistré est repris tel quel, sans nouvel appel au modèle. La reprise explicite garde le verrou, la sauvegarde et les contrôles du dépôt, du modèle et des tests.

Pour une mission déjà bloquée en V4.12.4 avec `chain` à 3/3 sans plan enregistré, attendre que la passerelle soit disponible puis choisir **Vérifier et reprendre**. Après les vérifications et la sauvegarde, le moteur conserve les trois essais et réserve uniquement le secours. Ne pas supprimer le point de reprise, créer une nouvelle mission ou effacer une pause. Un plan existant reste prioritaire.

Le test `python -B tests/test_planning_recovery.py` utilise une mission fictive et des réponses simulées. Il couvre le redémarrage, la limite persistante, la reprise après troncature, la compatibilité avec les anciens points de reprise et les erreurs Git. La simulation `python -B tests/Validation412.py` utilise un dépôt Git temporaire. Ces essais ne valident pas la réponse du modèle installé sur un PC.

## Pause d’une mission et installation avec la passerelle désactivée

Dans la Ménagerie, **Pause mission** permet de choisir une mission de développement, même lorsque la passerelle est désactivée. La demande est locale et persistante. À la prochaine vérification, Lapinou la confirme dans l’historique. Une tâche déjà commencée peut se terminer avant la pause. La pause ne ferme pas Ollama et n’arrête pas les autres missions. **Vérifier et reprendre** déclenche les contrôles habituels et conserve les sauvegardes. Une reprise refusée maintient la pause.

Avec la tâche Windows désactivée, l’installateur vérifie le lanceur géré, prépare le moteur et sauvegarde la tâche avant de modifier son action. La tâche reste désactivée et aucun premier cycle n’est annoncé. La passerelle doit être réactivée séparément. Le changement de version n’autorise pas une reprise de mission en pause. Un lanceur personnalisé ou dont l’empreinte est inconnue est refusé. Pour les V4.12.3 et V4.12.4, la vérification repose sur la transformation réversible du lanceur géré V4.12.2.


Pour une mise à jour depuis un lanceur géré, si le fichier `active` existe, son contenu doit correspondre au commit de `boot.json`. Un fichier vide ne confirme pas l’activation. Ne pas créer de marqueur manuellement. En cas de divergence, arrêter la migration et vérifier l’état réel avant toute réparation.
