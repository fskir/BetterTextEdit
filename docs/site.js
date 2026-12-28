const root = document.documentElement;
const theme = document.querySelector('#theme');
const lang = document.querySelector('#lang');
const buttons = [...document.querySelectorAll('[data-view]')];
const slides = [...document.querySelectorAll('.stage a')];
const notes = [
  ['⌘⇧M switches views in the editor. Click the screenshot to enlarge.', '⌘⇧M переключает режим в редакторе. Нажми на снимок, чтобы увеличить.'],
  ['The same file with line numbers and Markdown syntax.', 'Тот же файл с номерами строк и разметкой Markdown.'],
  ['Choose a language, theme and tab width in Settings.', 'Выбирай язык, тему и ширину табуляции в настройках.']
];
let slide = 0;
function show(i) {
  slide = i;
  buttons.forEach((b,j) => {
    b.setAttribute('aria-pressed',String(j===i));
    slides[j].hidden = j!==i;
  });
  document.querySelector('.demo p:last-child').textContent = notes[i][Number(root.lang==='ru')];
}
buttons.forEach((b,i) => b.onclick = () => show(i));
const texts = [...document.querySelectorAll('[data-ru],[data-label],[data-alt]')].map(el => {
  const prop = el.dataset.label ? 'ariaLabel' : el.dataset.alt ? 'alt' : 'textContent';
  return {el,prop,en:el[prop],ru:el.dataset.ru || el.dataset.label || el.dataset.alt};
});
function translate(code) {
  root.lang = code;
  lang.textContent = code==='ru'?'EN':'RU';
  texts.forEach(t => t.el[t.prop] = t[code]);
  show(slide);
  document.dispatchEvent(new Event("languagechange"));
}
translate(navigator.language.startsWith('ru')?'ru':'en');
lang.onclick = () => translate(root.lang==='ru'?'en':'ru');
root.classList.toggle('dark',matchMedia('(prefers-color-scheme: dark)').matches);
theme.onclick = () => {
  const toggle = () => {root.classList.toggle('dark')};
  if (document.startViewTransition && !matchMedia('(prefers-reduced-motion: reduce)').matches)
    document.startViewTransition(toggle);
  else toggle();
};

// Keep structured answers in sync with the visible FAQ in both languages.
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
