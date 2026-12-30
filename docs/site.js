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
  return {el,prop,en:el.dataset.en ?? el[prop],ru:el.dataset.ru || el.dataset.label || el.dataset.alt};
});
function localText(en, ru) {
  if (root.lang === 'ru') return ru;
  return siteTranslations[en]?.[siteLocales.indexOf(root.lang)] ?? en;
}
// Use the script URL as a stable base even after switching between directory depths.
const siteBase = new URL('.', document.currentScript.src);
const canonical = document.querySelector('link[rel=canonical]');
const urls = new Map([...document.querySelectorAll('link[hreflang]')]
  .filter(link => link.hreflang !== 'x-default').map(link => [link.hreflang, link.href]));
const paths = new Map([...urls.keys()].map(code =>
  [code, new URL(code === 'en' ? './' : code + '/', siteBase).pathname]));
const software = document.getElementById('software');
const questions = document.getElementById('questions');
const appData = JSON.parse(software.textContent);
const faqData = JSON.parse(questions.textContent);

function updateMetadata(code) {
  const page = pageInfo[code];
  const url = urls.get(code);
  document.title = page.title;
  document.querySelector('meta[name=description]').content = page.description;
  canonical.href = url;
  for (const [key, value] of Object.entries({
    title: page.title, description: page.description, locale: page.locale, 'image:alt': page.alt, url
  })) document.querySelector('meta[property="og:' + key + '"]').content = value;
  appData.description = page.description;
  appData.offers.url = url + '#install';
  software.textContent = JSON.stringify(appData);
  document.querySelectorAll('.faq details').forEach((item, i) => {
    const entry = faqData.mainEntity[i];
    entry.name = item.querySelector('summary').textContent;
    entry.acceptedAnswer.text = item.querySelector('p').textContent;
  });
  questions.textContent = JSON.stringify(faqData);
}

function translate(code) {
  root.lang = lang.value = code;
  slides.forEach((link, index) => {
    const url = new URL('images/2.0/' + code + '/' + buttons[index].dataset.view + '.png', siteBase);
    link.href = url;
    link.querySelector('img').src = url;
  });
  texts.forEach(t => t.el[t.prop] = localText(t.en,t.ru));
  updateMetadata(code);
  show(slide);
  document.dispatchEvent(new Event('languagechange'));
  updateLocaleCode();
}
function updateLocaleCode() {
  document.getElementById('locale-code').textContent = root.lang.split('-')[0].toUpperCase() + ' ▾';
}

// Resolve relative assets once, before the first change of directory depth.
const shared = document.querySelectorAll('a[download], link[rel=icon], link[rel=stylesheet], link[rel=preload], .brand img, script[src]');
function pinResources() {
  for (const el of shared) {
    const attr = el.hasAttribute('src') ? 'src' : 'href';
    if (el.getAttribute(attr) !== el[attr]) el.setAttribute(attr, el[attr]);
  }
}
lang.value = root.lang;
updateLocaleCode();
show(slide);
lang.onchange = () => {
  const code = lang.value;
  if (code === root.lang) return;
  if (location.protocol !== 'file:') {
    pinResources();
    history.pushState(null, '', paths.get(code) + location.search + location.hash);
  }
  translate(code);
};
window.addEventListener('popstate', () => {
  const path = location.pathname.replace(/index\.html$/, '');
  for (const [code, route] of paths) {
    if (path === route && code !== root.lang) translate(code);
  }
});
root.classList.toggle('dark',matchMedia('(prefers-color-scheme: dark)').matches);
theme.onclick = () => {
  const toggle = () => {root.classList.toggle('dark')};
  if (document.startViewTransition && !matchMedia('(prefers-reduced-motion: reduce)').matches)
    document.startViewTransition(toggle);
  else toggle();
};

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
