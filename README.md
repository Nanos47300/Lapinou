# Lapinou

Gestionnaire de projets et de mises à jour pour Windows.

## Distribution

Les installateurs PowerShell sont distribués dans les [Releases GitHub](https://github.com/Nanos47300/Lapinou/releases).

Ce dépôt est indépendant des projets gérés par Lapinou. Les configurations locales et données personnelles ne doivent pas y être publiées.

## Tests d'intégration

Ce dépôt comprend des tests d'intégration pour la validation de la version V4.12 sur la branche `developpement-autonome-v4.12`. Les tests couvrent la continuité, les points de contrôle, la récupération, la livraison et le suivi des agents.

## Nouveaux tests d'intégration

Les nouveaux tests d'intégration suivants ont été ajoutés pour couvrir les aspects suivants : 
- Récupération après interruption de mission
- Bounded retries
- Préservation du travail accompli
- Continuation de tâches indépendantes
- Rapport précis de l'activité des agents

Ces tests sont exécutés dans des environnements de test isolés et ne modifient jamais le pont en cours ou les contrôles de sécurité.
