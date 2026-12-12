# Lapinou 4.7 | Candidate Windows

La branche de stabilisation contient les modules complets. La V4.6 officielle reste disponible pendant les essais. Aucun fichier de configuration utilisateur ne fait partie du paquet.

## Construction et vérification

Depuis la racine du dépôt, sous Windows PowerShell 5.1 en mode STA, exécuter les commandes suivantes dans une session de test dédiée.

```powershell
$file = & .\build\Construire.ps1
& .\tests\Windows47.ps1 -Installer $file
```

Le script de test déplace les variables de profil du processus vers un répertoire temporaire et isole les événements et les verrous nommés. La compilation produit `dist/Lapinou-V4.7-Installation.ps1`. Le paramètre `-CheckOnly` contrôle la cohérence interne. Une exécution normale installe ou répare les modules manquants. Le paramètre `-Repair` force leur reconstruction. La compilation du lanceur graphique se fait localement avec le compilateur .NET de Windows PowerShell. Le programme utilise les droits du compte courant.

## Comportement

- Le raccourci de démarrage appelle le lanceur graphique avec `/auto` à l’ouverture de session. Le raccourci du bureau réaffiche l’instance active. Quitter volontairement suspend les relances du lanceur pour la session en cours.
- Le garde Python existant reste indépendant. Ses autres services et les données de l’utilisateur restent en place. Le journal de surveillance est accessible avec **Journal**.
- Le moteur partage le verrou de l’ancienne console. Une session CMR47 en cours reste active jusqu’à sa fermeture. La nouvelle logique entre en service au prochain démarrage du moteur.
- En mode Web, le moteur évite la détection USB et conserve la synchronisation Git. En mode Android, il vérifie le téléphone connu, les sessions Flutter et le caractère débogable de l’application. Les échecs d’attachement déclenchent une attente progressive de 30 secondes à 15 minutes.
- L’installation de Lapinou est autonome. Les opérations CMR47 nécessitent toujours le dépôt CMR47 local, ses scripts sous `tool`, sa configuration locale et les outils correspondants. Aucune clé ni aucun projet ne doit être ajouté au paquet.
- L’installateur attend le signal de démarrage WinForms. En cas d’échec contrôlé, il rétablit les fichiers et les raccourcis précédents. Cette vérification ne couvre pas une coupure de courant. Les trois dernières sauvegardes gérées et vérifiées sont conservées. Les anciennes archives externes et les copies de récupération sont exclues de la rotation.

## Publication

Le workflow de publication ne s’exécute que sur demande pour le SHA complet de main validé sur PC. Il relance les tests Windows et atteste le fichier exact avant publication sous le nom attendu par la V4.6. Une fusion seule ne publie rien.

Le centre 4.7 vérifie le SHA-256 officiel et l’attestation de provenance du workflow sur main avec GitHub CLI. En cas d’indisponibilité de la vérification, il refuse l’exécution. La V4.6 déjà installée ne dispose pas de ce contrôle d’attestation. Le premier passage doit être vérifié séparément. Le mode silencieux existant et la confirmation de l’utilisateur restent respectés.

Avant publication, contrôler dans la session Windows normale les tâches planifiées, le démarrage après redémarrage, l’absence de consoles visibles sur plusieurs cycles, le passage Web et Android, le hot reload sur appareil, la récupération par le centre installé et le parcours de publication sans modifier de projet de production.
