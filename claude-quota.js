// Quota Claude → notification macOS
// Lit l'usage de ton abonnement Claude (fenêtre de 5 h + limite hebdomadaire)
// et l'affiche en notification. Aucune dépendance : JavaScript for Automation (JXA).
//
// Test manuel :  osascript -l JavaScript ~/.claude-quota/claude-quota.js

ObjC.import('Foundation');

// ---------- Réglages ----------
const SEUIL_ALERTE = 80;      // % à partir duquel la notification sonne en alerte
const SON_NORMAL   = '';      // '' = silencieux pour le rappel normal
const SON_ALERTE   = 'Sosumi';
// ------------------------------

const app = Application.currentApplication();
app.includeStandardAdditions = true;

const JOURS = ['dim.', 'lun.', 'mar.', 'mer.', 'jeu.', 'ven.', 'sam.'];

function notifier(titre, sousTitre, message, son) {
  const opts = { withTitle: titre, subtitle: sousTitre };
  if (son) opts.soundName = son;
  app.displayNotification(message, opts);
}

function deuxChiffres(n) { return (n < 10 ? '0' : '') + n; }

function formatReset(iso, avecJour) {
  if (!iso) return '';
  const d = new Date(iso);
  if (isNaN(d.getTime())) return '';
  const heure = deuxChiffres(d.getHours()) + 'h' + deuxChiffres(d.getMinutes());
  return avecJour ? JOURS[d.getDay()] + ' ' + heure : heure;
}

function lireToken() {
  // Jeton OAuth enregistré par Claude Code dans le Trousseau macOS
  const brut = app.doShellScript("security find-generic-password -s 'Claude Code-credentials' -w");
  const json = JSON.parse(brut);
  return json.claudeAiOauth.accessToken;
}

function recupererUsage(token) {
  // Appel via curl. Le jeton passe par l'entrée standard (curl -K -) :
  // il n'apparaît jamais dans la liste des processus.
  const config = 'header = "Authorization: Bearer ' + token + '"';
  const cmd = 'printf %s ' + quoted(config) +
    " | /usr/bin/curl -s -m 15 -K - -H 'anthropic-beta: oauth-2025-04-20'" +
    " -H 'Accept: application/json' -w '\\n%{http_code}'" +
    ' https://api.anthropic.com/api/oauth/usage';
  let sortie;
  try {
    sortie = app.doShellScript(cmd);
  } catch (e) {
    return { statut: 0, corps: null };   // curl a échoué (pas de réseau, délai dépassé…)
  }
  // doShellScript remplace les \n par des \r
  const lignes = sortie.replace(/\r/g, '\n');
  const coupe = lignes.lastIndexOf('\n');
  const statut = parseInt(lignes.slice(coupe + 1), 10) || 0;
  const corps = coupe > 0 ? lignes.slice(0, coupe) : '';
  return { statut: statut, corps: corps || null };
}

function quoted(s) {
  return "'" + s.replace(/'/g, "'\\''") + "'";
}

function run(argv) {
  let token;
  try {
    token = lireToken();
  } catch (e) {
    notifier('Quota Claude', 'Connexion introuvable',
      'Ouvre le Terminal, lance « claude » puis /login pour connecter ton compte.', 'Basso');
    return;
  }

  const r = recupererUsage(token);
  if (r.statut === 401 || r.statut === 403) {
    notifier('Quota Claude', 'Session expirée',
      'Lance « claude » une fois dans le Terminal pour rafraîchir la connexion.', 'Basso');
    return;
  }
  if (r.statut !== 200 || !r.corps) {
    notifier('Quota Claude', 'Impossible de lire le quota',
      r.statut ? 'Erreur serveur (' + r.statut + '). Nouvel essai au prochain rappel.'
               : 'Pas de connexion Internet ?', '');
    return;
  }

  const u = JSON.parse(r.corps);
  const h5 = u.five_hour || {};
  const s7 = u.seven_day || {};
  const pct5 = Math.round(h5.utilization || 0);
  const pct7 = Math.round(s7.utilization || 0);
  const max = Math.max(pct5, pct7);

  let message = 'Session 5 h : ' + pct5 + ' %';
  const r5 = formatReset(h5.resets_at, false);
  if (r5) message += ' (reset ' + r5 + ')';
  message += '\nSemaine : ' + pct7 + ' %';
  const r7 = formatReset(s7.resets_at, true);
  if (r7) message += ' (reset ' + r7 + ')';

  if (max >= SEUIL_ALERTE) {
    notifier('⚠️ Quota Claude presque atteint', 'Il te reste ' + (100 - max) + ' %', message, SON_ALERTE);
  } else {
    notifier('Quota Claude', 'Il te reste ' + (100 - max) + ' %', message, SON_NORMAL);
  }

  if (argv && argv.indexOf('--print') !== -1) return message;
}
