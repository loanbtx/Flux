# Flux — contexte pour Claude

App iPhone personnelle pour regarder YouTube : le site mobile de YouTube dans des vues web (WKWebView),
avec une interface proche de l'app officielle et les publicités bloquées.

## Ce que fait l'app
- Deux vues web : le fil (accueil, abonnements, recherche, chaînes) et le lecteur, ouvert par-dessus.
- Mini-lecteur en bas de l'écran pour continuer à écouter en naviguant (toucher ou balayer vers le haut = déplier,
  balayer vers le bas = fermer).
- Plein écran façon YouTube : double-toucher à gauche / droite = ±10 s, barre de lecture large,
  rotation forcée en paysage même avec le verrouillage d'orientation.
- Le son joue même avec le bouton silencieux de l'iPhone.
- Blocage réseau des domaines publicitaires ; scripts injectés dans la page (`Scripts.swift`).

## Où est quoi
- `Flux/FluxApp.swift` : point d'entrée (UIKit), contrôleur racine qui règle la barre d'état et la barre d'accueil.
- `Flux/AppModel.swift` : état de l'app (mode du lecteur, orientation, gestes), les deux vues web, geste « tirer la vidéo vers le bas ».
- `Flux/MainView.swift` : écran principal, mise en page continue du lecteur (`PlayerLayout`), mini-lecteur.
- `Flux/WebViews.swift` : délégués des vues web, blocage pub, rotation forcée (`OrientationController`).
- `Flux/PlayerModel.swift` : état du lecteur lu dans la page et commandes envoyées.
- `Flux/PlayerOverlay.swift` : commandes du plein écran, panneau de réglages, barre de lecture.
- `Flux/Scripts.swift` : JavaScript injecté dans YouTube.
- `Flux/DebugConsole.swift` : outils de test (versions Debug seulement) :
  mode muet `defaults write com.perso.flux FluxTestMute -bool YES`, et console `Documents/flux-command.js`.

## Principes de l'interface
- Inspiration : les interactions de Taras (@tar_uniqueee, designer chez Shopify), notamment son « Music player expand interaction ».
- Le lecteur déplié est une seule surface collée sous la barre d'état (pas de fil visible derrière, pas de poignée) :
  avec les commentaires de YouTube par-dessus, plusieurs couches devenaient confuses. Le fil ne réapparaît,
  en retrait et assombri, que pendant le geste vers le mini-lecteur.
- Le fil passe sous la barre d'état (flou natif par-dessus) : l'en-tête de YouTube est décalé en CSS avec
  `env(safe-area-inset-top)` (voir `Scripts.swift`).
- Une seule mise en page continue entre mini-lecteur et lecteur déplié, qui suit le doigt.
- La vue web du lecteur ne change jamais de taille pendant ces transitions : on la rétrécit à l'affichage
  (échelle), sinon YouTube recalcule sa page à chaque image et ça saccade. La découpe (hauteur + coins) est
  faite par un calque UIKit (`ClippedHost` dans `MainView.swift`), pas par `.mask` de SwiftUI qui redessinait
  toute la vue web à chaque image. Pas d'ombre ni de `clipShape` sur les grandes vues pendant le geste.
- Dépôt : github.com/loanbtx/Flux (privé, branche `main`).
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
