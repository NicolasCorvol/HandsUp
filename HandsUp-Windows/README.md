# HandsUp pour Windows

Une petite fenêtre flottante qui montre ce que font vos conversations de l'onglet **Code** de l'application Claude. Repliez-la et faites autre chose : elle clignote quand un agent a terminé ou vous attend. Un clic sur un agent ouvre sa conversation.

C'est l'adaptation pour Windows 11 de [HandsUp](https://github.com/NicolasCorvol/HandsUp), l'application macOS de Nicolas Corvol ([licence MIT](../LICENSE)). Projet indépendant, ni fait ni approuvé par Anthropic.

## Installer

Il faut Windows 11 et le SDK .NET 10 de Microsoft. Dans ce dossier, lancez :

```powershell
powershell -ExecutionPolicy Bypass -File .\compiler.ps1
```

Le script crée `build\HandsUp.exe`, puis lance les vérifications automatiques. Elles n'utilisent que des fichiers fictifs. Double-cliquez ensuite sur `build\HandsUp.exe`.

Pour que HandsUp s'ouvre tout seul, activez « Ouvrir HandsUp avec Claude Code » dans son menu (voir plus bas).

Pour recompiler après une modification du code, quittez d'abord HandsUp.

## Utiliser

- **Clic sur un agent** : ouvre sa conversation dans Claude.
- **Ctrl+Alt+H**, depuis n'importe quel programme : ouvre la conversation qui vous attend depuis le plus longtemps. Si personne n'attend, montre la fenêtre. Si un autre programme utilise déjà ce raccourci, le menu le dit.
- **Glisser** la fenêtre : la place où vous voulez. Elle s'en souvient.
- **Flèche du coin** : replie la fenêtre en une bande de têtes contre le bord de l'écran. Elle reste repliée : la bande clignote une seconde quand un agent a terminé ou vous attend, et un clic dessus la déplie.
- **Flèche d'un agent, ou nom d'un projet** : le plie. Un agent se déplie quand son état change.
- **Clic droit sur un agent** : le renommer, le mettre en sommeil, changer sa couleur ou le personnage du projet.
- **Lune** : met la fenêtre en pause, pour 30 minutes, 1 heure, 2 heures, jusqu'à 9 h, jusqu'à l'heure que vous tapez (« 14h30 ») ou jusqu'à ce que vous repreniez. Elle ne clignote plus, et le temps restant s'affiche à côté de la lune. À la fin d'une pause minutée, elle clignote si quelque chose est arrivé, sans confettis.
- **Mettre en sommeil**, par un clic droit sur un agent ou sur le nom d'un projet, de 10 minutes à 2 heures ou jusqu'à 9 h : il reste dans la liste avec une petite lune, mais ne fait plus clignoter la fenêtre et ne compte plus parmi ceux qui vous attendent. À son réveil, la fenêtre clignote s'il a terminé ou s'il vous attend. « Réveiller » est dans le même menu.
- **« … »**, ou l'icône près de l'horloge : les options, et Quitter.
- **Pendant votre absence** : le PC ne se met pas en veille tant qu'un agent travaille (à décocher dans les options), et la fenêtre clignote toutes les cinq minutes si un agent vous attend. À votre retour, après cinq minutes sans clavier ni souris ou une session verrouillée, un bandeau résume ce qui s'est passé, en haut de la fenêtre dépliée. Un clic le ferme.

## Ce que fait la fenêtre

- **Ordre** : ceux qui vous attendent passent en haut, le plus ancien d'abord. L'ordre ne change jamais tant que la souris est sur la fenêtre.
- **Icône près de l'horloge** : elle porte le nombre d'agents qui vous attendent. Windows 11 la range souvent sous la petite flèche `^` : faites-la glisser à côté de l'horloge pour la voir toujours.
- **Confettis** : dans la fenêtre dépliée, quand au moins deux agents ont travaillé en même temps et que le dernier termine.

| État affiché | Ce que cela veut dire |
| --- | --- |
| Travaille | l'agent est en train de travailler |
| Terminé | il a fini, à vous de lire |
| Attend votre accord | il demande une autorisation |
| Pose une question | il attend votre réponse |
| Prêt | conversation ouverte, rien n'a encore été demandé |

Le personnage s'anime quand l'agent travaille, vous attend ou vient de terminer. Le reste du temps, ou si les animations sont désactivées dans Windows, il ne bouge pas, et il n'y a pas de confettis.

## Les trois options à activer vous-même

Elles sont éteintes au départ. Chacune ajoute quelques lignes aux réglages de Claude Code (`%USERPROFILE%\.claude\settings.json`), **valables pour tous vos projets**. HandsUp vous demande votre accord et copie d'abord ce fichier à côté. Elles valent pour les conversations ouvertes ensuite. Le même menu les retire.

- **Ouvrir HandsUp avec Claude Code** : HandsUp s'ouvre quand une conversation commence ou quand vous envoyez un message.
- **Suivre les tâches de fond** : distingue « Terminé » de « a répondu, mais des tâches tournent encore ». Un relevé de plus de 30 minutes est oublié.
- **Répondre aux demandes depuis HandsUp** : ajoute les boutons Autoriser, Refuser et Répondre. À lire avant de l'activer :
  - **Autoriser est un vrai accord.** La commande est lancée ou le fichier est modifié, parfois sans retour possible.
  - Les boutons marchent même si la demande est repliée : dépliez-la pour la lire en entier.
  - Claude Code lance alors `build\HandsUp.exe` à chaque demande. Un programme capable de remplacer ce fichier, un agent qui travaille dans ce dossier compris, pourrait tout approuver.
  - Ce que l'agent demande est affiché, jamais enregistré ni envoyé.
  - Les plans, les réponses en texte libre et les demandes des sous-agents restent dans Claude.
  - HandsUp fermé, rien ne change : Claude pose ses questions comme d'habitude.

Si vous déplacez le dossier, retirez ces options avant, et réactivez-les après.

## Bon à savoir

- **Jauge de l'abonnement** : elle n'apparaît que si Claude Code est aussi connecté à votre compte en dehors de l'application Claude, ce qui n'est pas le cas par défaut. Sans cela, HandsUp marche normalement, sans jauge.
- **« Terminer la session »** existe sur Mac, pas ici : Windows n'offre qu'un arrêt brutal, qui pourrait interrompre un travail en cours. Fermez la conversation dans Claude.
- Une conversation lancée dans un terminal ou dans VS Code est listée, mais un clic ne l'ouvre pas.
- HandsUp ne lit pas le contenu de vos conversations, seulement leur titre, leur dossier et leur état.
- Il s'appuie sur des fichiers non documentés de Claude Code : une mise à jour de Claude peut le casser.
- Ses propres réglages sont dans `%USERPROFILE%\.handsup`.

## Désinstaller

1. Dans le menu, retirez les options cochées qui commencent par « Répondre aux demandes », « Suivre les tâches » et « Ouvrir HandsUp ».
2. Quittez HandsUp.
3. Supprimez ce dossier et `%USERPROFILE%\.handsup`.

Les copies `settings.json.handsup-sauvegarde-…`, dans `%USERPROFILE%\.claude`, peuvent alors être supprimées aussi.
