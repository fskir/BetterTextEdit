const root = document.documentElement;
const theme = document.querySelector('#theme');
const lang = document.querySelector('#lang');
const buttons = [...document.querySelectorAll('[data-view]')];
const slides = [...document.querySelectorAll('.stage a')];
const notes = [
  ['⌘⇧M switches views in the editor. Click the screenshot to enlarge.', '⌘⇧M переключает режим в редакторе. Нажми на снимок, чтобы увеличить.'],
  ['The same file as plain Markdown source.', 'Тот же файл в виде исходника Markdown.'],
  ['Choose the compact title bar or a separate row for tabs in Settings.', 'В настройках можно выбрать вкладки в заголовке окна или отдельную строку.']
];
let slide = 0;
function show(i) {
  slide = i;
  buttons.forEach((b,j) => {
    b.setAttribute('aria-pressed',String(j===i));
    slides[j].hidden = j!==i;
  });
  document.querySelector('.demo p:last-child').textContent = i && !['en','ru'].includes(root.lang) ? slides[i].querySelector('img').alt : localText(...notes[i]);
}
buttons.forEach((b,i) => b.onclick = () => show(i));
const texts = [...document.querySelectorAll('[data-ru],[data-label],[data-alt]')].map(el => {
  const prop = el.dataset.label ? 'ariaLabel' : el.dataset.alt ? 'alt' : 'textContent';
  return {el,prop,en:el[prop],ru:el.dataset.ru || el.dataset.label || el.dataset.alt};
});
let available = '1.0.0';
function localText(en, ru) {
  if (root.lang === 'ru') return ru;
  return siteTranslations[en]?.[siteLocales.indexOf(root.lang)] ?? en;
}
function renderDownloads() {
  const link = texts.find(t => t.el.matches('.release'));
  link.el.textContent = localText(link.en,link.ru).replace('1.0.0',available);
  if (available !== '1.0.0') document.querySelector('#available').textContent = 'BetterTextEdit ' + available;
}
function translate(code) {
  root.lang = lang.value = code;
  document.getElementById('locale-code').textContent = code.split('-')[0].toUpperCase() + ' ▾';
  texts.forEach(t => t.el[t.prop] = localText(t.en,t.ru));
  document.title = 'BetterTextEdit 2.0.0 — ' + document.querySelector('h1').textContent.trim();
  document.querySelector('meta[name=description]').content = document.querySelector('.hero p').textContent;
  renderDownloads();
  show(slide);
  document.dispatchEvent(new Event('languagechange'));
}
function preferredLanguage() {
  const codes = ['en','ru',...siteLocales];
  try {
    const saved = localStorage.getItem('bte.lang');
    if (codes.includes(saved)) return saved;
  } catch {}
  for (const language of navigator.languages) {
    const base = language.split('-')[0];
    if (base==='zh') return 'zh-Hans';
    if (base==='pt') return 'pt-BR';
    if (codes.includes(base)) return base;
  }
  return 'en';
}
translate(preferredLanguage());
lang.onchange = () => {
  translate(lang.value);
  try { localStorage.setItem('bte.lang',lang.value); } catch {}
};
root.classList.toggle('dark',matchMedia('(prefers-color-scheme: dark)').matches);
theme.onclick = () => {
  const toggle = () => {root.classList.toggle('dark')};
  if (document.startViewTransition && !matchMedia('(prefers-reduced-motion: reduce)').matches)
    document.startViewTransition(toggle);
  else toggle();
};

// Keep structured answers in sync with the visible FAQ in every language.
const faqData = document.createElement('script');
faqData.type = 'application/ld+json';
document.head.append(faqData);
function updateFAQ() {
  faqData.textContent = JSON.stringify({
    '@context': 'https://schema.org', '@type': 'FAQPage',
    mainEntity: [...document.querySelectorAll('.faq details')].map(item => ({
      '@type': 'Question', name: item.querySelector('summary').textContent,
      acceptedAnswer: {'@type': 'Answer', text: item.querySelector('p').textContent}
    }))
  });
}
document.addEventListener('languagechange', updateFAQ);
updateFAQ();

document.querySelector('.tabs').hidden = false;
const menu = document.getElementById('menu');
const toggleMenu = document.getElementById('toggle');
toggleMenu.hidden = lang.hidden = theme.hidden = false;
function openMenu(open) {
  toggleMenu.setAttribute('aria-expanded', String(open));
  menu.classList.toggle('open', open);
}
toggleMenu.onclick = () => openMenu(!menu.classList.contains('open'));
document.addEventListener('click', event => {
  if (!toggleMenu.contains(event.target)) openMenu(false);
});
document.addEventListener('keydown', event => {
  if (event.key === 'Escape' && menu.classList.contains('open')) {
    openMenu(false);
    toggleMenu.focus();
  }
});

const share = document.querySelector('.share');
const address = share.querySelector('input');
const feedback = share.querySelector('[role=status]');
share.hidden = false;
address.value = document.querySelector('link[rel=canonical]').href;
share.querySelector('button').onclick = async () => {
  try {
    await navigator.clipboard.writeText(address.value);
    feedback.textContent = localText('Link copied','Ссылка скопирована');
  } catch {
    address.hidden = false;
    address.select();
  }
};
document.addEventListener('languagechange', () => { feedback.textContent = ''; });

// Keep the working static links until both public Apple silicon assets exist.
async function updateDownloads() {
  const repo = 'fskir/BetterTextEdit';
  const response = await fetch('https://api.github.com/repos/' + repo + '/releases/latest',
    {credentials:'omit', referrerPolicy:'no-referrer'});
  if (!response.ok) return;
  const release = await response.json();
  if (release.tag_name !== 'v2.0.0' || release.draft || release.prerelease) return;
  const base = 'https://github.com/' + repo + '/releases/';
  const urls = ['dmg','zip'].map(ext => release.assets.find(a =>
    a.state === 'uploaded' && a.size > 0 && a.browser_download_url.startsWith(base + 'download/v2.0.0/') &&
    /^BetterTextEdit.*\./i.test(a.name) && !/intel|x86/i.test(a.name) && a.name.toLowerCase().endsWith('.' + ext)
  )?.browser_download_url);
  if (!urls.every(Boolean)) return;
  document.querySelectorAll('#install .links a[href*="/download/"]').forEach((a,i) => a.href = urls[i]);
  const releaseLink = document.querySelector('#install .release');
  releaseLink.href = base + 'tag/v2.0.0';
  available = '2.0.0';
  renderDownloads();
}
updateDownloads().catch(() => {});
