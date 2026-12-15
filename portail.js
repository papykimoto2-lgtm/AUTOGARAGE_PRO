/* AutoGarage Pro — Portail client (module 12).
   - Génère portail-client.html (marque + URL + clé PUBLIQUE injectées ; aucun secret).
   - Génère/révoque les codes d'accès clients via les RPC sécurisées (portail_definir_code / portail_revoquer).
   Dépend de : cloud.js (_cloudToken), DB.clients, toast(), localStorage gp_parametrage. */
(function () {
  'use strict';
  var ALPHA = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789'; /* sans caractères ambigus */
  var actifs = {};

  function esc(s) { return String(s == null ? '' : s).replace(/[&<>"']/g, function (c) { return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]; }); }
  function t(m, k) { if (typeof toast === 'function') toast(m, k || 'info'); }
  function conn() { return { url: String(window._SUPA_URL || 'https://seppjannzatoduoperxn.supabase.co').replace(/\/$/, ''), key: window._SUPA_KEY || '' }; }
  function cfg() { var c = {}; try { c = JSON.parse(localStorage.getItem('gp_parametrage') || '{}'); } catch (e) { /* ignoré */ } return c; }
  function demo() { try { return localStorage.getItem('gp_demo') === '1' || !!localStorage.getItem('gp_trial'); } catch (e) { return false; } }
  function genCode() {
    var b = new Uint8Array(10); crypto.getRandomValues(b);
    var s = ''; for (var i = 0; i < b.length; i++) s += ALPHA[b[i] % ALPHA.length];
    return s.slice(0, 5) + '-' + s.slice(5);
  }
  function rpc(name, body) {
    var c = conn(), tok = typeof window._cloudToken === 'function' ? window._cloudToken() : null;
    if (!tok) return Promise.reject(new Error('Connexion cloud requise (compte avec e-mail).'));
    return fetch(c.url + '/rest/v1/rpc/' + name, { method: 'POST', headers: { 'Content-Type': 'application/json', apikey: c.key, Authorization: 'Bearer ' + tok }, body: JSON.stringify(body || {}) })
      .then(function (r) { return r.text().then(function (x) { var j = null; try { j = x ? JSON.parse(x) : null; } catch (e) { /* ignoré */ } if (!r.ok) throw new Error((j && j.message) || 'Erreur ' + r.status); return j; }); });
  }

  function loadActifs() {
    return rpc('portail_acces_actifs').then(function (rows) { actifs = {}; (rows || []).forEach(function (r) { actifs[r.client_id] = r.derniere_connexion || ''; }); }).catch(function () { actifs = {}; });
  }

  window.portailGenerer = function () {
    if (demo()) { t('Indisponible en essai/démo : connectez un compte cloud.', 'error'); return; }
    var c = conn(), p = cfg();
    if (!c.key) { t('Clé Supabase manquante.', 'error'); return; }
    fetch('portail-client.html', { cache: 'no-store' }).then(function (r) { if (!r.ok) throw new Error('modèle introuvable'); return r.text(); }).then(function (tpl) {
      var brand = { nom: p['prm-raison'] || '', tel: p['prm-mobile'] || p['prm-tel'] || '', adresse: [p['prm-adresse'], p['prm-ville']].filter(Boolean).join(', '), couleur: '#f97316', url: c.url, key: c.key };
      var json = JSON.stringify(brand).replace(/</g, '\\u003c');
      var out = tpl.replace(/\/\*__CFG__\*\/[\s\S]*?\/\*__END__\*\//, function () { return '/*__CFG__*/' + json + '/*__END__*/'; })
                   .replace('__SUPA_ORIGIN__', function () { return c.url; });
      var a = document.createElement('a');
      a.href = URL.createObjectURL(new Blob([out], { type: 'text/html' }));
      a.download = 'portail-client.html';
      document.body.appendChild(a); a.click(); a.remove();
      setTimeout(function () { URL.revokeObjectURL(a.href); }, 5000);
      t('Portail généré ✔ — publiez ce fichier sur votre hébergement.', 'success');
    }).catch(function (e) { t('Échec : ' + e.message, 'error'); });
  };

  window.portailCode = function () {
    var sel = document.getElementById('ptl-client'), id = sel && sel.value;
    if (!id) { t('Choisissez un client.', 'error'); return; }
    var code = genCode(), cl = (typeof DB !== 'undefined' && DB.clients || []).filter(function (x) { return String(x.id) === String(id); })[0] || {};
    rpc('portail_definir_code', { p_client_id: String(id), p_code: code }).then(function () {
      var link = (document.getElementById('ptl-url') || {}).value || '';
      var msg = 'Bonjour ' + (cl.nom || '') + ', votre espace client ' + (cfg()['prm-raison'] || '') + ' est prêt.\n' + (link ? 'Lien : ' + link + '\n' : '') + 'Identifiant : votre téléphone, e-mail ou plaque.\nCode d\'accès : ' + code + '\nGardez ce code confidentiel.';
      var box = document.getElementById('ptl-res');
      box.innerHTML = '<div style="font-size:12px;color:var(--text-sub)">Affiché une seule fois :</div><div style="font:700 22px monospace;letter-spacing:2px;margin:6px 0">' + esc(code) + '</div><textarea id="ptl-msg" class="form-control" rows="5" readonly>' + esc(msg) + '</textarea><div style="margin-top:8px;display:flex;gap:8px;flex-wrap:wrap"><button class="btn btn-primary btn-sm" onclick="portailCopier()">📋 Copier le message</button>' + (cl.wa || cl.tel ? '<a class="btn btn-sm" target="_blank" rel="noopener noreferrer" href="https://wa.me/' + esc(String(cl.wa || cl.tel).replace(/\D/g, '')) + '?text=' + encodeURIComponent(msg) + '">💬 WhatsApp</a>' : '') + '</div>';
      loadActifs().then(portailRender);
    }).catch(function (e) { t(e.message, 'error'); });
  };
  window.portailCopier = function () { var x = document.getElementById('ptl-msg'); if (!x) return; x.select(); try { navigator.clipboard.writeText(x.value); } catch (e) { document.execCommand('copy'); } t('Message copié', 'success'); };
  window.portailRevoquer = function (id) {
    if (!confirm('Révoquer l\'accès de ce client ?')) return;
    rpc('portail_revoquer', { p_client_id: String(id) }).then(function () { t('Accès révoqué', 'success'); return loadActifs(); }).then(portailRender).catch(function (e) { t(e.message, 'error'); });
  };

  window.portailRender = function () {
    var host = document.getElementById('ptl-card'); if (!host) return;
    var keep = { res: (document.getElementById('ptl-res') || {}).innerHTML || '', url: (document.getElementById('ptl-url') || {}).value || '', sel: (document.getElementById('ptl-client') || {}).value || '' };
    var cs = (typeof DB !== 'undefined' && DB.clients) || [];
    var rows = Object.keys(actifs).map(function (id) {
      var c = cs.filter(function (x) { return String(x.id) === id; })[0];
      return '<div style="display:flex;justify-content:space-between;gap:8px;padding:6px 0;border-top:1px solid var(--border,#eee)"><span>' + esc(c ? c.nom : '#' + id) + '<small style="display:block;color:var(--text-sub)">Dernière connexion : ' + (actifs[id] ? esc(new Date(actifs[id]).toLocaleString('fr-FR')) : 'jamais') + '</small></span><button class="btn btn-sm" onclick="portailRevoquer(\'' + esc(id).replace(/'/g, '') + '\')">Révoquer</button></div>';
    }).join('');
    var opts = cs.map(function (c) { return '<option value="' + esc(c.id) + '">' + esc(c.nom) + (c.tel ? ' — ' + esc(c.tel) : '') + '</option>'; }).join('');
    host.innerHTML = '<div class="card-title" style="margin-bottom:6px">🌐 Portail client</div>' +
      '<div style="font-size:12px;color:var(--text-sub);margin-bottom:12px">Espace en ligne pour vos clients : véhicules, interventions, factures, carnet d\'entretien. Accès par code personnel.</div>' +
      '<button class="btn btn-primary btn-sm" onclick="portailGenerer()">📤 Générer le portail client</button> ' +
      '<div style="font-size:12px;color:var(--text-sub);margin:6px 0 14px">Télécharge <b>portail-client.html</b> : publiez-le sur votre hébergement (Vercel, Netlify, OVH…).</div>' +
      '<label class="form-label">Adresse publique du portail (pour le message client)</label><input id="ptl-url" class="form-control" placeholder="https://portail.mongarage.ci" maxlength="200">' +
      '<label class="form-label" style="margin-top:10px">Donner un accès à un client</label><div style="display:flex;gap:8px"><select id="ptl-client" class="form-control"><option value="">— Choisir —</option>' + opts + '</select><button class="btn btn-primary btn-sm" onclick="portailCode()">🔑 Générer le code</button></div>' +
      '<div id="ptl-res" style="margin-top:10px"></div>' +
      '<div style="margin-top:12px;font-weight:600;font-size:13px">Accès actifs (' + Object.keys(actifs).length + ')</div>' + (rows || '<div style="font-size:12px;color:var(--text-sub)">Aucun.</div>');
    document.getElementById('ptl-res').innerHTML = keep.res; document.getElementById('ptl-url').value = keep.url; document.getElementById('ptl-client').value = keep.sel;
  };

  function mount() {
    var page = document.getElementById('page-parametrage'); if (!page || document.getElementById('ptl-card')) return;
    var card = document.createElement('div'); card.className = 'card'; card.id = 'ptl-card'; card.style.cssText = 'padding:22px;margin-top:20px;max-width:640px';
    page.appendChild(card); portailRender();
    if (!demo()) loadActifs().then(portailRender);
    else card.insertAdjacentHTML('beforeend', '<div style="margin-top:10px;font-size:12px;color:#b45309">Mode essai/démo : connexion cloud requise pour activer le portail.</div>');
  }
  function init() {
    mount();
    var orig = window.loadParametrage;
    if (typeof orig === 'function' && !orig._ptl) {
      window.loadParametrage = function () { var r = orig.apply(this, arguments); mount(); if (!demo()) loadActifs().then(portailRender); else portailRender(); return r; };
      window.loadParametrage._ptl = true;
    }
  }
  if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', init); else init();
})();
