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
- `Flux/FluxApp.swift` : app, écran principal, mini-lecteur.
- `Flux/WebViews.swift` : les deux vues web, délégués, blocage pub, rotation.
- `Flux/PlayerModel.swift` : état du lecteur lu dans la page et commandes envoyées.
- `Flux/PlayerOverlay.swift` : commandes du plein écran.
- `Flux/Scripts.swift` : JavaScript injecté dans YouTube.
- `Flux/DebugConsole.swift` : outils de test (versions Debug seulement) :
  mode muet `defaults write com.perso.flux FluxTestMute -bool YES`, et console `Documents/flux-command.js`.
- Dépôt : github.com/loanbtx/Flux (privé, branche `main`).
- Dossier : `~/Dropbox/00_Claude_Code/Flux` (avant : `~/Developer/Flux`), synchronisé entre le Mac mini et le MacBook.

## Compiler et installer
- Projet Xcode `Flux.xcodeproj`, iOS 17 minimum, identifiant `com.perso.flux`, équipe de signature `Y8KCT8R6V7`.
- Il faut **Xcode complet** sur le Mac (pas seulement les Command Line Tools).
- Simulateur iPhone pour tester ; installation sur l'iPhone par câble depuis Xcode.
- Les compilations vont dans DerivedData (hors Dropbox) ; `xcuserdata/` est ignoré par git.

## Règles de travail
- Commit + push sur GitHub à la fin d'une séance.
- Ne pas travailler sur ce projet sur les deux Mac en même temps.

## Journal
<!-- À mettre à jour en fin de séance : date, ce qui a été fait, ce qui reste. -->
- 2026-12-14 : rangé dans Dropbox/00_Claude_Code, mis sous git et sur GitHub (dépôt privé).
