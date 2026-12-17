# Flux — contexte pour Claude

App iPhone personnelle pour regarder YouTube : fil natif en SwiftUI (données lues directement dans l'API interne
de YouTube), lecteur = page mobile de YouTube dans une vue web (WKWebView), publicités bloquées.

## Ce que fait l'app
- Fil natif : onglets Accueil, Abonnements, Recherche (suggestions, recherches récentes), Vous (compte, historique,
  à regarder plus tard, « J'aime »), pages de chaîne (Vidéos / Shorts). Défilement infini, tirer pour actualiser.
- Une seule vue web : le lecteur, ouvert par-dessus. Les liens touchés dedans (chaîne, playlist) s'ouvrent dans le
  fil natif (`route` dans `AppModel.swift`, via `navigation/resolve_url`).
- Connexion : feuille web sur la page Google (l'utilisateur se connecte lui-même) ; l'app réutilise ensuite les
  cookies des vues web pour signer ses appels (en-tête `SAPISIDHASH`).
- Mini-lecteur en bas de l'écran pour continuer à écouter en naviguant (toucher ou balayer vers le haut = déplier,
  balayer vers le bas = fermer).
- Plein écran façon YouTube : double-toucher à gauche / droite = ±10 s, barre de lecture large,
  rotation forcée en paysage même avec le verrouillage d'orientation.
- Le son joue même avec le bouton silencieux de l'iPhone.
- Blocage réseau des domaines publicitaires ; scripts injectés dans la page (`Scripts.swift`).

## Où est quoi
- `Flux/FluxApp.swift` : point d'entrée (UIKit), contrôleur racine qui règle la barre d'état et la barre d'accueil.
- `Flux/AppModel.swift` : état de l'app (mode du lecteur, orientation, gestes), vue web du lecteur, vignette de
  chargement, `play` / `openVideo` / `route`, geste « tirer la vidéo vers le bas ».
- `Flux/YouTubeAPI.swift` : client de l'API interne (client MWEB, version et identifiant visiteur relus une fois par jour).
- `Flux/YTModels.swift`, `Flux/YTParser.swift` : modèles et lecture des réponses (formats lockupViewModel,
  videoWithContextRenderer, shortsLockupViewModel, en-tête de chaîne…).
- `Flux/NativeRoot.swift` (onglets), `Flux/Navigation.swift` (routeur, compte), `Flux/Feed.swift` (listes, cartes),
  `Flux/Screens.swift` (écrans, feuille web), `Flux/RemoteImage.swift` (cache d'images).
- `Flux/MainView.swift` : écran principal, mise en page continue du lecteur (`PlayerLayout`), mini-lecteur.
- `Flux/WebViews.swift` : délégués des vues web, blocage pub, rotation forcée (`OrientationController`).
- `Flux/PlayerModel.swift` : état du lecteur lu dans la page et commandes envoyées.
- `Flux/PlayerOverlay.swift` : commandes du plein écran, panneau de réglages, barre de lecture.
- `Flux/Scripts.swift` : JavaScript injecté dans YouTube.
- `Flux/DebugConsole.swift` : outils de test (versions Debug seulement) :
  mode muet `defaults write com.perso.flux FluxTestMute -bool YES`, et console `Documents/flux-command.js`
  (JavaScript, ou `//native state|tab home|search …|play <id>|channel <UC…>|route <url>|minimize|close`,
  voir `DebugCommands.swift`).

## Principes de l'interface
- Inspiration : les interactions de Taras (@tar_uniqueee, designer chez Shopify), notamment son « Music player expand interaction ».
- Le lecteur déplié est une seule surface collée sous la barre d'état (pas de fil visible derrière, pas de poignée) :
  avec les commentaires de YouTube par-dessus, plusieurs couches devenaient confuses. Le fil ne réapparaît,
  en retrait et assombri, que pendant le geste vers le mini-lecteur.
- Le fil est natif : barres iOS standard avec leur flou, barre d'onglets maison (hauteur `pivotBarHeight`),
  le mini-lecteur flotte juste au-dessus. Les écrans du fil n'observent pas l'état du lecteur (`FluxActions`),
  sinon chaque image d'un geste redessinerait tout le fil.
- Accueil déconnecté et sans historique : YouTube ne renvoie aucune vidéo (message « historique désactivé ») ;
  c'est normal, l'app affiche ce message avec un bouton de connexion.
- Page du lecteur : la carte arrondie sous la vidéo chevauche le bas de la vidéo (bande blanche arrondie posée
  sur `#player-container-id`, coins noirs de YouTube retirés), et les panneaux de YouTube (Mix, commentaires)
  démarrent au même endroit : une seule carte, la vidéo se voit dans les coins (`Scripts.swift`).
  Quand la page défile (classe `flux-scrolled`), la bande s'efface et la vidéo prend des coins arrondis en bas
  avec une ombre (`overflow: hidden !important` obligatoire, YouTube force `visible`).
  La barre de filtres « Tout / Pour vous » (`ytm-related-chip-cloud-renderer`) n'est plus collante : elle défile
  avec la page (collée, elle laissait un grand blanc sous la vidéo).
- Une seule mise en page continue entre mini-lecteur et lecteur déplié, qui suit le doigt.
- « Tirer vers le bas » réduit le lecteur depuis la vidéo, et aussi depuis le reste de la page quand elle est tout
  en haut et qu'aucun panneau de YouTube n'est ouvert (la page signale `panel` ; `PlayerPan` dans `AppModel.swift`).
  Pas de rebond de la vue web du lecteur (il ouvrait un trou noir sous la vidéo).
- Icône : bouton lecture de YouTube retourné vers la gauche, dessinée par script (`Flux/Assets.xcassets`).
- Pendant le geste lecteur ↔ mini, la carte reste blanche et opaque (elle ne devient la barre translucide qu'à la
  fin) et la page sous la vidéo est couverte d'un voile blanc (`ClippedHost`) puis coupée : on ne voit que la vidéo
  qui rétrécit, jamais la page tassée dans une colonne. La bande blanche du bas de la vidéo est retirée dès que le
  lecteur n'est plus déplié (classe `flux-compact` posée par l'app, un appel par changement d'état).
- Fluidité de la page du lecteur : pas d'écouteur tactile non passif sur toute la page (WebKit attendrait le
  JavaScript de YouTube avant chaque défilement) ; le « mode ambiant » de YouTube (toiles floutées) est retiré ;
  au défilement, on n'anime que des opacités (pas d'ombre ni d'arrondi animés, qui se repeignent à chaque image).
- La marge du mini-lecteur en bas du fil change sans animation (animée, elle recalculait les quatre onglets à
  chaque image de la réduction).
- Mesures (Debug) : `//native perf reset` puis `//native perf` (images en retard, recalculs de vues) ;
  `//native drag 300` fige le lecteur au milieu du geste pour une capture.
- La vue web du lecteur ne change jamais de taille pendant ces transitions : on la rétrécit à l'affichage
  (échelle), sinon YouTube recalcule sa page à chaque image et ça saccade. La découpe (hauteur + coins) est
  faite par un calque UIKit (`ClippedHost` dans `MainView.swift`), pas par `.mask` de SwiftUI qui redessinait
  toute la vue web à chaque image. Pas d'ombre ni de `clipShape` sur les grandes vues pendant le geste.
- Dépôt : github.com/loanbtx/Flux (public, branche `main`).
- Dossier : `~/Dropbox/00_Claude_Code/Flux` (avant : `~/Developer/Flux`), synchronisé entre le Mac mini et le MacBook.

## Compiler et installer
- Projet Xcode `Flux.xcodeproj`, iOS 17 minimum, identifiant `com.perso.flux`, équipe de signature `Y8KCT8R6V7`.
- Il faut **Xcode complet** sur le Mac (pas seulement les Command Line Tools), dans /Applications et sélectionné
  avec `sudo xcode-select -s /Applications/Xcode.app/Contents/Developer`.
- Simulateur iPhone pour tester ; installation sur l'iPhone par câble depuis Xcode.
- Les compilations vont dans DerivedData (hors Dropbox) ; `xcuserdata/` est ignoré par git.

## Règles de travail
- Commit + push sur GitHub à la fin d'une séance.
- Ne pas travailler sur ce projet sur les deux Mac en même temps.

## Journal
<!-- À mettre à jour en fin de séance : date, ce qui a été fait, ce qui reste. -->
- 2026-12-14 : rangé dans Dropbox/00_Claude_Code, mis sous git et sur GitHub (dépôt privé).
- 2026-12-14 (soir) : réécriture de l'interface (carte du lecteur, fil qui recule, mini-lecteur flottant,
  geste continu), corrections du plein écran (vidéo décalée au retour, rebascule en paysage),
  commandes plein écran revues. Compilé avec Xcode 26.6 et vérifié sur simulateur (ouverture, mini-lecteur,
  entrée/sortie du plein écran, gestes tirer/pousser, panneau de réglages, vitesse). Reste à tester sur l'iPhone.
  Piège : le geste « tirer la vidéo vers le bas » est posé sur un conteneur autour de la vue web du lecteur.
  Posé sur la vue web, WebKit l'annule ; posé sur la vue racine, il bloque les boutons SwiftUI.
- 2026-12-15 : premier essai sur iPhone. Plantage au démarrage corrigé (scène déclarée dans `Flux-Info.plist`).
  Bande blanche en haut du fil supprimée, lecteur déplié simplifié, script du fil allégé (fluidité),
  pubs sautées sans accélération ×16 (son décalé au démarrage). Le son est à revérifier sur l'iPhone.
- 2026-12-15 (matin) : réduction du lecteur allégée (découpe par calque, plus de masque SwiftUI, ombre seulement
  au repos, voile noir plein écran sur le fil). Vérifié sur simulateur, installé sur l'iPhone.
  À faire : juger sur l'iPhone la fluidité de la réduction et le son au démarrage d'une vidéo (après une pub
  et sans pub). Pour installer depuis l'autre Mac : se connecter au compte Apple dans Xcode (Réglages → Comptes),
  sinon la signature échoue (« No Accounts »).
- 2026-12-15 (fin de matinée) : option B : fil natif en SwiftUI à la place de la vue web du fil (API interne de
  YouTube, cookies des vues web), lecteur web conservé. Vignette affichée tout de suite à l'ouverture d'une vidéo,
  titre immédiat dans le mini-lecteur, événements lecture/pause poussés par la page. Testé sur simulateur (muet) :
  recherche + défilement infini, chaîne (vidéos, Shorts en grille), lien de chaîne depuis le lecteur, mini-lecteur,
  geste vers le bas, plein écran paysage et retour, feuille de connexion. Installé sur l'iPhone.
  À faire sur l'iPhone : se connecter (onglet Vous), vérifier accueil / abonnements / historique connectés.
- 2026-12-15 (midi) : vidéo qui passe sous la carte arrondie du lecteur, panneaux Mix / commentaires collés sous
  la vidéo (plus de bout de titre qui dépasse). Vérifié sur simulateur, installé sur l'iPhone.
- 2026-12-15 (après-midi) : barre de filtres des vidéos suivantes recollée sous la vidéo (un bout de contenu
  restait visible entre les deux au défilement). Visible seulement connecté : à vérifier sur l'iPhone.
- 2026-12-15 (après-midi) : tirer vers le bas depuis le titre réduit aussi le lecteur (page en haut, pas de panneau
  ouvert), rebond supprimé, nouvelle icône. Vérifié sur simulateur (titre → mini ; page défilée → défile ;
  commentaires ouverts → restent / se ferment par leur poignée). Installé sur l'iPhone.
- 2026-12-15 (après-midi) : barre de filtres des vidéos suivantes rendue non collante. Installé sur l'iPhone.
- 2026-12-15 (après-midi) : la bande blanche arrondie sous la vidéo s'efface au défilement. Installé sur l'iPhone.
- 2026-12-15 (après-midi) : bande arrondie gardée au défilement, avec une ombre légère dessous. Installé sur l'iPhone.
- 2026-12-15 (après-midi) : au défilement, vidéo arrondie en bas avec ombre au lieu de la bande blanche. Installé sur l'iPhone.
- 2026-12-15 (après-midi) : passe fluidité et bugs du lecteur : écouteurs tactiles passifs, mode ambiant retiré,
  ombre au défilement en fondu d'opacité, geste vers le mini sans page tassée ni carte transparente, bande blanche
  retirée du mini-lecteur, marge du fil non animée. Batterie de tests passée sur simulateur. iPhone non joignable :
  à installer.
- 2026-12-15 : passe fluidité et bugs du lecteur enregistrée sur GitHub (c97687a).
  Reste à faire : l'installer sur l'iPhone (il n'était pas joignable) et y juger la fluidité.
- 2026-12-17 : dépôt GitHub passé en public.
