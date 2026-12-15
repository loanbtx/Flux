import Foundation

/// JavaScript injecté dans chaque page YouTube.
/// - masque les blocs publicitaires et les incitations à installer l'app officielle ;
/// - saute les pubs vidéo (clic sur « Ignorer », sinon avance jusqu'à la fin, son coupé) ;
/// - en paysage sur une vidéo, étire le lecteur sur tout l'écran.
///
/// Les sélecteurs CSS dépendent du site de YouTube : c'est ici qu'il faudra
/// corriger si YouTube change sa page.
enum Scripts {
    static let injected = #"""
    (() => {
      if (window.__flux) return;
      // Deux vues web : « browser » (le fil) et « player » (le lecteur, qui peut être réduit).
      const ROLE = window.__fluxRole || 'browser';
      const post = (obj) => { try { window.webkit.messageHandlers.flux.postMessage(obj); } catch (e) {} };

      const CSS = `
        ytm-promoted-sparkles-web-renderer,
        ytm-promoted-video-renderer,
        ytm-companion-ad-renderer,
        ytm-ad-slot-renderer,
        ad-slot-renderer,
        ytm-in-feed-ad-layout-renderer,
        ytm-banner-promo-renderer,
        ytm-mealbar-promo-renderer,
        ytm-paid-content-overlay-renderer,
        ytm-statement-banner-renderer,
        ytm-rich-item-renderer:has(ad-slot-renderer),
        ytm-rich-item-renderer:has(ytm-ad-slot-renderer),
        ytm-item-section-renderer:has(ytm-promoted-sparkles-web-renderer),
        .ytp-ad-overlay-container,
        .ytp-ad-image-overlay,
        .ytp-featured-product,
        .open-app-button,
        .ytm-app-upsell
        { display: none !important; }

        /* Vue lecteur : pas d'en-tête YouTube ni de barre d'onglets (l'app a les siens). */
        html.flux-player ytm-mobile-topbar-renderer,
        html.flux-player .mobile-topbar-header,
        html.flux-player ytm-pivot-bar-renderer,
        html.flux-player .pivot-bar
        { display: none !important; }
        html.flux-player #app { padding-top: 0 !important; }
        html.flux-player .ytp-unmute { display: none !important; }
        html.flux-player #player-container-id { top: 0 !important; }
        html.flux-player ytm-app > div:first-child:empty { display: none !important; }
        /* « Mode ambiant » de YouTube : deux toiles floutées redessinées à chaque image de la vidéo,
           cachées derrière le lecteur. Invisibles mais coûteuses (défilement, geste) : retirées. */
        html.flux-player ytm-cinematic-container-renderer,
        html.flux-player .player-cinematics
        { display: none !important; }

        /* Carte arrondie sous la vidéo : YouTube la dessine avec deux coins noirs posés sur le
           contenu, si bien que les arrondis laissent voir du noir. On les retire et on pose à la
           place une bande de la couleur de la page, arrondie, sur le bas de la vidéo : la vidéo
           passe sous la carte et se voit dans les coins. La bande suit le lecteur (fixe) quand
           la page défile. Pas en paysage (plein écran). */
        html.flux-player .watch-below-the-player::before,
        html.flux-player .watch-below-the-player::after
        { display: none !important; }
        html.flux-player:not(.flux-landscape) #player-container-id::after {
          content: '';
          position: absolute;
          left: 0; right: 0; bottom: -1px;
          height: 15px;
          background: #fff;
          border-radius: 14px 14px 0 0;
          z-index: 50;
          pointer-events: none;
          transition: opacity 0.15s;
        }
        /* Quand la page défile : la bande blanche s'efface et c'est la vidéo qui prend des coins
           arrondis en bas, avec une ombre douce. Le contenu passe sous un lecteur arrondi.
           Pour rester fluide : l'arrondi coupe les enfants du lecteur (pas le lecteur lui-même,
           sinon l'ombre serait coupée aussi) et n'est pas animé ; l'ombre est celle d'un calque
           de la forme du bas de la vidéo, derrière elle, qui apparaît en fondu (opacité : rien à repeindre). */
        html.flux-player:not(.flux-landscape) #player-container-id::before {
          content: '';
          position: absolute;
          left: 0; right: 0; bottom: 0;
          height: 40px;
          border-radius: 0 0 14px 14px;
          box-shadow: 0 6px 16px rgba(0, 0, 0, 0.24);
          z-index: -1;
          pointer-events: none;
          opacity: 0;
          transition: opacity 0.15s;
        }
        html.flux-player.flux-scrolled:not(.flux-panel) #player-container-id::after,
        html.flux-player.flux-compact #player-container-id::after { opacity: 0; }
        html.flux-player.flux-scrolled:not(.flux-panel):not(.flux-landscape) #player-container-id::before {
          opacity: 1;
        }
        html.flux-player.flux-scrolled:not(.flux-panel):not(.flux-landscape) #player-container-id > * {
          border-radius: 0 0 14px 14px !important;
          overflow: hidden !important;
        }
        /* Panneaux de YouTube (playlist / Mix, commentaires, description) : collés sous la vidéo
           avec le même arrondi, au lieu de laisser dépasser un morceau de la carte du titre. */
        html.flux-player:not(.flux-landscape) ytm-engagement-panel {
          top: calc(56.25vw - 14px) !important;
          height: calc(100dvh - 56.25vw + 14px) !important;
        }
        /* Barre de filtres des vidéos suivantes (« Tout », « Pour vous »…) : YouTube la colle sous la
           vidéo pendant le défilement, avec un grand blanc dessous. Elle défile avec la page. */
        html.flux-player ytm-related-chip-cloud-renderer {
          position: static !important;
          top: auto !important;
        }
        html.flux-player:not(.flux-landscape) ytm-engagement-panel .engagement-panel-container {
          border-radius: 14px 14px 0 0 !important;
        }

        /* Fil : la vue web passe sous la barre d'état ; l'en-tête et la barre de filtres
           de YouTube se décalent d'autant, et sortent entièrement quand ils se cachent. */
        html.flux-browser ytm-mobile-topbar-renderer {
          padding-top: env(safe-area-inset-top) !important;
          background: var(--yt-spec-base-background, #fff);
        }
        html.flux-browser ytm-mobile-topbar-renderer.out {
          top: calc(-48px - env(safe-area-inset-top)) !important;
        }
        html.flux-browser #app { padding-top: calc(48px + env(safe-area-inset-top)) !important; }
        html.flux-browser .chip-bar:not(.filter-chip-bar-out) {
          transform: translateY(env(safe-area-inset-top)) !important;
        }

        html.flux-landscape, html.flux-landscape body { overflow: hidden !important; }
        html.flux-landscape #player-container-id {
          position: fixed !important;
          inset: 0 !important;
          width: 100vw !important;
          height: 100vh !important;
          max-height: none !important;
          margin: 0 !important;
          padding: 0 !important;
          transform: none !important;
          z-index: 2147483647 !important;
          background: #000 !important;
        }
        html.flux-landscape #player-container-id #player,
        html.flux-landscape #player-container-id .html5-video-player,
        html.flux-landscape #player-container-id .html5-video-container {
          width: 100% !important;
          height: 100% !important;
          padding: 0 !important;
        }
        /* En plein écran, les commandes natives de l'app remplacent celles de YouTube. */
        html.flux-landscape #player-control-container,
        html.flux-landscape ytm-custom-control,
        html.flux-landscape .player-controls-background,
        html.flux-landscape .player-controls-content,
        html.flux-landscape .ytp-chrome-top,
        html.flux-landscape .ytp-chrome-bottom,
        html.flux-landscape .ytp-gradient-top,
        html.flux-landscape .ytp-gradient-bottom,
        html.flux-landscape .ytp-unmute
        { display: none !important; }

        html.flux-landscape #player-container-id video {
          width: 100% !important;
          height: 100% !important;
          left: 0 !important;
          top: 0 !important;
          object-fit: contain !important;
        }
      `;

      const SKIP_BUTTONS = [
        '.ytp-ad-skip-button',
        '.ytp-ad-skip-button-modern',
        '.ytp-skip-ad-button',
        '.ytp-ad-skip-button-slot button',
        'button.ytp-ad-skip-button-container'
      ].join(',');

      let landscape = false;
      let mutedByFlux = false;
      let resyncAfterAd = false;
      let adStartedAt = 0;      // horodatage du début de la pub en cours (0 = pas de pub)
      let adCount = 0;

      // Journal envoyé à l'app (visible dans les logs Xcode, préfixe [Flux]).
      function log(msg) {
        try { window.webkit.messageHandlers.flux.postMessage({log: String(msg)}); } catch (e) {}
      }

      function ensureStyle() {
        if (document.getElementById('flux-style')) return;
        const style = document.createElement('style');
        style.id = 'flux-style';
        style.textContent = CSS;
        (document.head || document.documentElement).appendChild(style);
        document.documentElement.classList.add(ROLE === 'player' ? 'flux-player' : 'flux-browser');
      }

      function applyLandscape() {
        const onWatch = location.pathname.startsWith('/watch');
        // « flux-landscape » = la vidéo remplit toute la vue (plein écran ou mini-lecteur).
        document.documentElement.classList.toggle('flux-landscape', ROLE === 'player' && landscape && onWatch);
        // Paysage forcé par le bouton plein écran : on revient en portrait en quittant la vidéo.
        if (ROLE === 'player' && forcedLandscape && !onWatch) requestFullscreen(false);
      }

      // --- Bouton plein écran (les flèches) -> l'app bascule elle-même en paysage ---
      let forcedLandscape = false;
      let lastFullscreenRequest = 0;
      function requestFullscreen(value) {
        const now = Date.now();
        if (now - lastFullscreenRequest < 600) return;   // évite les doubles appuis
        lastFullscreenRequest = now;
        log('plein écran demandé : ' + value);
        post({fullscreen: value});
      }
      const toggleFullscreen = () => requestFullscreen('toggle');

      // YouTube passe par ces fonctions du navigateur pour le plein écran : on les remplace
      // pour que l'app gère la rotation (au lieu du lecteur plein écran d'iOS).
      HTMLVideoElement.prototype.webkitEnterFullscreen = toggleFullscreen;
      HTMLVideoElement.prototype.webkitEnterFullScreen = toggleFullscreen;
      Element.prototype.requestFullscreen = function () { toggleFullscreen(); return Promise.resolve(); };
      Element.prototype.webkitRequestFullscreen = toggleFullscreen;
      Element.prototype.webkitRequestFullScreen = toggleFullscreen;

      // Filet de sécurité : appui direct sur le bouton du lecteur.
      const FULLSCREEN_BUTTONS = '.fullscreen-icon, .ytp-fullscreen-button, ' +
        'button[aria-label*="plein écran" i], button[aria-label*="full screen" i], button[aria-label*="fullscreen" i]';
      // YouTube écoute les événements tactiles autant que le clic : on les intercepte tous,
      // et on déclenche la bascule au relâchement du doigt (touchend) ou au clic.
      // Les événements tactiles sont écoutés en mode « passif » : un écouteur tactile non passif
      // sur toute la page oblige WebKit à attendre le JavaScript de YouTube avant chaque
      // défilement (saccades). En passif, on peut toujours arrêter leur propagation.
      ['touchstart', 'touchend', 'pointerdown', 'pointerup', 'mousedown', 'mouseup', 'click'].forEach(type => {
        const touch = type.startsWith('touch');
        window.addEventListener(type, (e) => {
          const btn = e.target && e.target.closest && e.target.closest(FULLSCREEN_BUTTONS);
          if (!btn) return;
          if (!touch) e.preventDefault();
          e.stopImmediatePropagation();
          if (type === 'touchend' || type === 'click') toggleFullscreen();
        }, {capture: true, passive: touch});
      });

      function skipAds() {
        const player = document.querySelector('.html5-video-player');
        const video = player && player.querySelector('video');
        if (!video) return;

        const inAd = player.classList.contains('ad-showing') ||
                     player.classList.contains('ad-interrupting');

        if (inAd && !adStartedAt) {
          adStartedAt = Date.now();
          adCount++;
          log('PUB #' + adCount + ' détectée sur ' + location.pathname + location.search.slice(0, 20) +
              ' (durée pub ' + Math.round(video.duration) + 's)');
        } else if (!inAd && adStartedAt) {
          log('PUB #' + adCount + ' terminée après ' + ((Date.now() - adStartedAt) / 1000).toFixed(1) + 's');
          adStartedAt = 0;
        }

        if (inAd) {
          document.querySelectorAll(SKIP_BUTTONS).forEach(b => b.click());
          if (!video.muted) { video.muted = true; mutedByFlux = true; }
          // On saute à la fin de la pub. Pas d'accélération (×16) : en revenant à ×1,
          // WebKit décalait parfois le son par rapport à l'image.
          if (isFinite(video.duration) && video.duration > 0 &&
              video.currentTime < video.duration - 0.2) {
            video.currentTime = video.duration - 0.1;
          }
          resyncAfterAd = true;
        } else {
          if (mutedByFlux && !window.__fluxTestMute) { video.muted = false; }
          mutedByFlux = false;
          if (video.playbackRate > 2) { try { video.playbackRate = 1; } catch (e) {} }
          // Après une pub, la vidéo repart sur le même élément : un saut sur place
          // force WebKit à recaler le son sur l'image.
          if (resyncAfterAd && !video.paused && video.readyState >= 3) {
            resyncAfterAd = false;
            const t = video.currentTime;
            setTimeout(() => { if (!adStartedAt) video.currentTime = t + 0.25; }, 250);
          }
        }
      }

      // Boutons « Ouvrir app » : repérés par leur texte, plus stable que leurs classes.
      const OPEN_APP = /^(ouvrir( l['’])? ?app(li(cation)?)?|open( the)? app)$/i;
      function hideOpenAppButtons() {
        document.querySelectorAll('button:not([data-flux-checked]), a:not([data-flux-checked]), ' +
                                  'ytm-button-renderer:not([data-flux-checked])').forEach(el => {
          const text = (el.textContent || '').trim();
          if (text && text.length < 30 && OPEN_APP.test(text)) {
            (el.closest('ytm-button-renderer') || el).style.setProperty('display', 'none', 'important');
          }
          if (text) el.dataset.fluxChecked = '1';
        });
      }

      // Couleur du haut de la page, envoyée à l'app pour colorer la barre d'état.
      let lastTopColor = '';
      let safeTopProbe = null;
      function safeTop() {
        if (!safeTopProbe) {
          safeTopProbe = document.createElement('div');
          safeTopProbe.style.cssText = 'position:fixed;top:0;left:0;width:0;visibility:hidden;' +
                                       'pointer-events:none;height:env(safe-area-inset-top)';
          document.documentElement.appendChild(safeTopProbe);
        }
        return safeTopProbe.offsetHeight;
      }
      function reportTopColor() {
        // Juste sous la barre d'état (la page passe dessous).
        let el = document.elementFromPoint(window.innerWidth / 2, safeTop() + 2);
        let color = '';
        while (el) {
          const bg = getComputedStyle(el).backgroundColor;
          if (bg && bg !== 'transparent' && !/rgba\(.*,\s*0\)$/.test(bg)) { color = bg; break; }
          el = el.parentElement;
        }
        if (!color) color = 'rgb(255, 255, 255)';
        if (color !== lastTopColor && window.webkit && window.webkit.messageHandlers.flux) {
          lastTopColor = color;
          window.webkit.messageHandlers.flux.postMessage({topColor: color});
        }
      }

      // Le fil n'a pas de vidéo à surveiller : il tourne moins souvent, pour ne pas
      // gêner le défilement. Le lecteur garde un rythme rapide pour les pubs.
      let tickCount = 0;
      // Panneau de YouTube ouvert (commentaires, Mix, description) : l'app le sait, pour que
      // « tirer vers le bas » ferme le panneau au lieu de réduire le lecteur.
      let lastPanel = null;
      function reportPanel() {
        const open = [...document.querySelectorAll('ytm-engagement-panel')].some(e => {
          const cs = getComputedStyle(e);
          if (cs.display === 'none' || cs.visibility === 'hidden') return false;
          const b = e.getBoundingClientRect();
          return b.height > 0 && b.top < innerHeight - 1;
        });
        if (open !== lastPanel) {
          lastPanel = open;
          document.documentElement.classList.toggle('flux-panel', open);
          post({panel: open});
        }
      }

      // Page du lecteur défilée : la bande arrondie sous la vidéo s'efface (voir le CSS).
      if (ROLE === 'player') {
        const markScrolled = () => document.documentElement.classList.toggle('flux-scrolled', scrollY > 4);
        addEventListener('scroll', markScrolled, {passive: true});
      }

      function tick() {
        tickCount++;
        if (window.__fluxTestMute) document.querySelectorAll('video').forEach(v => { v.muted = true; });
        ensureStyle();
        applyLandscape();
        if (ROLE === 'player') { skipAds(); reportPanel(); bindSwipe(); }
        if (ROLE === 'browser' || tickCount % 5 === 0) hideOpenAppButtons();
        if (ROLE === 'browser') reportTopColor();
        if (typeof checkRedirect === 'function') checkRedirect();
      }

      // --- API du lecteur pour les commandes natives ---
      function moviePlayer() {
        return document.getElementById('movie_player') || document.querySelector('.html5-video-player');
      }

      function captionTracks(p) {
        let list = [];
        try {
          list = (p.getOption('captions', 'tracklist', {includeAsr: true}) || [])
            .map(t => ({code: t.languageCode, name: t.displayName || t.languageName || t.languageCode}));
        } catch (e) {}
        if (!list.length) {
          try {
            const r = p.getPlayerResponse && p.getPlayerResponse();
            const tracks = r && r.captions && r.captions.playerCaptionsTracklistRenderer &&
                           r.captions.playerCaptionsTracklistRenderer.captionTracks || [];
            list = tracks.map(t => ({
              code: t.languageCode,
              name: (t.name && (t.name.simpleText || (t.name.runs || []).map(x => x.text).join(''))) || t.languageCode
            }));
          } catch (e) {}
        }
        return list;
      }

      function playerState() {
        const onWatch = location.pathname.startsWith('/watch');
        const p = moviePlayer();
        const v = p && p.querySelector('video');
        if (!v || !onWatch) return JSON.stringify({ok: false, onWatch});
        const st = {ok: true, onWatch, t: v.currentTime || 0, d: isFinite(v.duration) ? v.duration : 0,
                    paused: v.paused, rate: v.playbackRate, inAd: !!adStartedAt,
                    title: '', qualities: [], quality: '', tracks: [], track: null, rates: []};
        try { st.title = p.getVideoData().title || ''; } catch (e) {}
        if (!st.title) st.title = document.title.replace(/ - YouTube$/, '');
        try { st.qualities = p.getAvailableQualityLevels() || []; } catch (e) {}
        try { st.quality = p.getPlaybackQuality() || ''; } catch (e) {}
        st.tracks = captionTracks(p);
        try { const t = p.getOption('captions', 'track'); st.track = (t && t.languageCode) || null; } catch (e) {}
        try { st.rates = p.getAvailablePlaybackRates() || []; } catch (e) {}
        if (!st.rates.length) st.rates = [0.25, 0.5, 0.75, 1, 1.25, 1.5, 1.75, 2];
        return JSON.stringify(st);
      }

      function playerCmd(name, arg) {
        const p = moviePlayer();
        const v = p && p.querySelector('video');
        if (!v) return 'no video';
        switch (name) {
          case 'toggle':
            if (v.paused) v.play(); else { allowPauseUntil = Date.now() + 1500; v.pause(); }
            break;
          case 'play': v.play(); break;
          case 'pause': allowPauseUntil = Date.now() + 1500; v.pause(); break;
          case 'seekTo': v.currentTime = Math.max(0, Math.min(arg, v.duration || arg)); break;
          case 'seekBy': v.currentTime = Math.max(0, Math.min(v.currentTime + arg, v.duration || 1e9)); break;
          case 'quality':
            try { p.setPlaybackQualityRange(arg, arg); } catch (e) {}
            try { p.setPlaybackQuality(arg); } catch (e) {}
            break;
          case 'captions':
            try {
              if (arg) { p.loadModule('captions'); p.setOption('captions', 'track', {languageCode: arg}); }
              else { p.setOption('captions', 'track', {}); p.unloadModule('captions'); }
            } catch (e) { return 'captions error ' + e; }
            break;
          case 'rate':
            try { p.setPlaybackRate(arg); } catch (e) { v.playbackRate = arg; }
            break;
          case 'next':
            try { p.nextVideo(); } catch (e) {
              const b = document.querySelector('.player-controls-next, .ytp-next-button');
              if (b) b.click();
            }
            break;
        }
        return 'ok';
      }

      // --- Geste en portrait sur le lecteur : balayer vers le haut = plein écran.
      //     (Tirer vers le bas est géré par l'app : le lecteur suit le doigt.) ---
      let swipe = null;
      let savedScroll = 0;

      // YouTube fixe la taille de la vidéo en pixels à chaque redimensionnement de la
      // fenêtre. Après une rotation ou une sortie du plein écran, ces valeurs sont
      // périmées et la vidéo se retrouve décalée : on relance son calcul plusieurs fois,
      // le temps que la rotation se termine.
      let relayoutTimers = [];
      function relayout() {
        relayoutTimers.forEach(clearTimeout);
        relayoutTimers = [0, 100, 300, 600].map(d => setTimeout(() => {
          window.dispatchEvent(new Event('resize'));
        }, d));
      }
      function playerArea() { return document.getElementById('player-container-id'); }
      window.addEventListener('touchstart', (e) => {
        swipe = null;
        if (ROLE !== 'player' || landscape || !location.pathname.startsWith('/watch') || e.touches.length !== 1) return;
        const area = playerArea();
        if (!area || !area.contains(e.target)) return;
        swipe = {x: e.touches[0].clientX, y: e.touches[0].clientY, t: Date.now(), vertical: false};
      }, {capture: true, passive: true});
      // touchmove / touchend : écoutés sur la zone de la vidéo seulement (voir plus haut,
      // un écouteur non passif sur toute la page ralentit tout le défilement).
      function onSwipeMove(e) {
        if (!swipe) return;
        const dx = e.touches[0].clientX - swipe.x, dy = e.touches[0].clientY - swipe.y;
        if (!swipe.vertical && Math.abs(dy) > 12 && Math.abs(dy) > Math.abs(dx) * 1.5) swipe.vertical = true;
        // Vers le haut : la page ne défile pas pendant le geste. Vers le bas, on laisse
        // faire : c'est le geste natif de l'app (le lecteur suit le doigt) qui le prend,
        // et WebKit l'annulerait si la page bloquait le toucher.
        if (swipe.vertical && dy < 0) e.preventDefault();
      }
      function onSwipeEnd(e) {
        if (!swipe) return;
        const s = swipe; swipe = null;
        if (!s.vertical) return;
        const t = e.changedTouches[0];
        const dy = t.clientY - s.y;
        if (Math.abs(dy) < 60 || Date.now() - s.t > 800) return;
        e.preventDefault();
        e.stopImmediatePropagation();
        if (dy < 0) requestFullscreen(true);
      }
      // YouTube peut recréer la zone du lecteur : on vérifie à chaque passage de `tick`.
      let swipeArea = null;
      function bindSwipe() {
        const area = playerArea();
        if (!area || area === swipeArea) return;
        swipeArea = area;
        area.addEventListener('touchmove', onSwipeMove, {capture: true, passive: false});
        area.addEventListener('touchend', onSwipeEnd, {capture: true, passive: false});
      }

      // --- Aiguillage entre le fil et le lecteur ---
      function parseURL(u) { try { return new URL(u, location.href); } catch (e) { return null; } }
      function isWatch(u) { const url = parseURL(u); return !!url && url.pathname.startsWith('/watch'); }
      function isYouTube(u) { const url = parseURL(u); return !!url && /^(m\.|www\.)?youtube\.com$/.test(url.hostname); }

      // Fil : ouvrir une vidéo l'envoie au lecteur au lieu de naviguer.
      // Lecteur : un lien vers autre chose qu'une vidéo (chaîne, Shorts…) s'ouvre dans le fil.
      function shouldRedirect(u) {
        if (!u || !isYouTube(u)) return null;
        if (ROLE === 'browser' && isWatch(u)) return {openVideo: parseURL(u).href};
        if (ROLE === 'player' && !isWatch(u)) return {openInBrowser: parseURL(u).href};
        return null;
      }
      document.addEventListener('click', (e) => {
        const a = e.target && e.target.closest && e.target.closest('a[href]');
        if (!a) return;
        const msg = shouldRedirect(a.getAttribute('href'));
        if (!msg) return;
        e.preventDefault();
        e.stopImmediatePropagation();
        post(msg);
      }, true);
      // Filet de sécurité : si la page a quand même changé d'adresse (navigation interne
      // de YouTube), on envoie l'adresse à la bonne vue et on revient en arrière.
      let lastRedirect = '';
      function checkRedirect() {
        if (location.href === 'about:blank' || location.href === lastRedirect) return;
        const msg = shouldRedirect(location.href);
        if (!msg) return;
        lastRedirect = location.href;
        post(msg);
        if (history.length > 1) history.back();
      }

      // --- Lecture en arrière-plan (vue lecteur) ---
      // YouTube met la vidéo en pause quand la page devient invisible : on lui dit
      // qu'elle reste visible, et on relance la lecture si iOS la coupe en arrière-plan.
      let inBackground = false;
      let wasPlaying = false;
      let allowPauseUntil = 0;
      if (ROLE === 'player') {
        try {
          Object.defineProperty(document, 'hidden', {get: () => false, configurable: true});
          Object.defineProperty(document, 'visibilityState', {get: () => 'visible', configurable: true});
          Object.defineProperty(document, 'webkitHidden', {get: () => false, configurable: true});
          Object.defineProperty(document, 'webkitVisibilityState', {get: () => 'visible', configurable: true});
        } catch (e) {}
        ['visibilitychange', 'webkitvisibilitychange'].forEach(type => {
          window.addEventListener(type, (e) => e.stopImmediatePropagation(), true);
          document.addEventListener(type, (e) => e.stopImmediatePropagation(), true);
        });
        document.addEventListener('pause', (e) => {
          const v = e.target;
          if (!inBackground || !wasPlaying || !(v instanceof HTMLVideoElement) || Date.now() < allowPauseUntil) return;
          log('pause en arrière-plan : relance');
          setTimeout(() => { v.play().catch(err => log('relance refusée : ' + err)); }, 80);
        }, true);
      }

      // --- Événements de la vidéo : l'app relit l'état tout de suite (au lieu d'attendre
      //     sa prochaine lecture régulière) et retire la vignette de chargement. ---
      if (ROLE === 'player') {
        ['playing', 'pause', 'ended', 'loadedmetadata', 'ratechange'].forEach(type => {
          document.addEventListener(type, (e) => {
            if (!(e.target instanceof HTMLVideoElement)) return;
            const p = document.querySelector('.html5-video-player');
            const ad = !!p && (p.classList.contains('ad-showing') || p.classList.contains('ad-interrupting'));
            post({media: type, ad});
          }, true);
        });
      }

      window.__flux = {
        setBackground(value) {
          const v = document.querySelector('.html5-video-player video') || document.querySelector('video');
          if (value && !inBackground) wasPlaying = !!v && !v.paused;
          inBackground = !!value;
        },
        // Appelé par l'app juste après le passage en arrière-plan : relance si iOS a coupé.
        resumeIfInterrupted() {
          const v = document.querySelector('.html5-video-player video') || document.querySelector('video');
          if (!inBackground || !wasPlaying || !v || !v.paused || Date.now() < allowPauseUntil) return 'rien';
          v.play().then(() => log('lecture relancée en arrière-plan'), e => log('relance refusée : ' + e));
          return 'relance';
        },
        allowPause() { allowPauseUntil = Date.now() + 1500; },
        pauseAll() { allowPauseUntil = Date.now() + 1500; document.querySelectorAll('video').forEach(v => v.pause()); },
        playerState,
        playerCmd,
        setLandscape(value, forced) {
          const was = landscape;
          landscape = !!value; forcedLandscape = !!forced;
          // On garde la position dans la page (commentaires…) le temps du plein écran.
          if (landscape && !was) savedScroll = window.scrollY;
          applyLandscape();
          if (!landscape && was) window.scrollTo(0, savedScroll);
          if (landscape !== was) relayout();
        },
        relayout,
        stats() { return {adCount, inAd: !!adStartedAt}; }
      };

      setInterval(tick, ROLE === 'player' ? 200 : 500);
      document.addEventListener('DOMContentLoaded', tick);
      tick();
    })();
    """#
}
