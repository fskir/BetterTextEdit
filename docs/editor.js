// The demo works entirely in memory. Treat all input as text, including HTML.
(() => {
  const $ = id => document.getElementById(id);
  const draft = $('draft');
  const files = [...document.querySelectorAll('[data-file]')];
  const actions = ['unique', 'sort', 'clean', 'format'];
  const t = localText;
  const examples = {
    list: () => t('Camera\nRain jacket\nSpare    battery\nCamera\nTrain tickets\nRain jacket',
                  'Фотоаппарат\nДождевик\nЗапасной    аккумулятор\nФотоаппарат\nБилеты на поезд\nДождевик'),
    note: () => t('# Weekend at Lake Tahoe\n\n**Saturday, 7:30 am** — Meet at the trailhead.\n\n- [ ] Pack coffee and a map\n- [ ] Hike to Eagle Falls\n- [ ] Watch the sunset at the lake',
                  '# Выходные на озере Тахо\n\n**Суббота, 7:30** — встречаемся у начала тропы.\n\n- [ ] Взять кофе и карту\n- [ ] Дойти до водопада\n- [ ] Встретить закат у озера'),
    own: () => ''
  };
  const docs = {};
  let file = 'note';
  const active = () => docs[file];
  function update() {
    const {value, history, preview} = active();
    const lines = value ? value.split('\n').length : 0;
    $('count').textContent = t('Lines', 'Строк') + ' · ' + lines;
    $('undo').hidden = preview;
    $('undo').disabled = !history.length;
    $('copy').disabled = $('save').disabled = !value;
    $('preview').hidden = !preview;
    draft.hidden = preview;
    $('format').textContent = preview ? t('Edit source', 'Исходник') : t('Preview','Просмотр');
    for (const id of actions) {
      $(id).hidden = id === 'format' ? file === 'list' : file === 'note' || preview;
      $(id).disabled = !value;
    }
  }
  function noteHint() {
    return active().preview
      ? t('Check off a task, then choose Edit source to see what changed.', 'Отметь задачу и нажми «Исходник», чтобы посмотреть, что изменилось.')
      : t('Change the title after #, then choose Preview.', 'Измени заголовок после # и нажми «Просмотр».');
  }
  function select(key) {
    file = key;
    docs[key] ??= {value:examples[key](), history:[], preview:key === 'note'};
    files.forEach(el => el.setAttribute('aria-pressed', String(el.dataset.file === key)));
    draft.value = active().value;
    draft.placeholder = t('Type or paste your text here…', 'Напиши или вставь текст…');
    if (active().preview) render();
    update();
    $('guide').textContent = active().dirty
      ? t('Keep editing or save your file.', 'Продолжай править или сохрани файл.')
      : key === 'note'
      ? noteHint()
      : key === 'own' ? t('Paste a list or note. Save the result as a file.', 'Вставь список или заметку. Результат можно сохранить в файл.')
      : t('Packed anything twice? Remove repeated lines in one click.', 'Кажется, кое-что взяли дважды. Убери повторяющиеся строки в один клик.');
  }
  files.forEach(el => el.onclick = () => {
    select(el.dataset.file);
    if (file === 'own' && !active().preview) draft.focus();
  });
  document.addEventListener('languagechange', () => {
    for (const key of Object.keys(docs)) if (!docs[key].dirty) docs[key].value = examples[key]();
    select(file);
  });
  function change(value, typing = false) {
    const doc = active();
    if (value === doc.value) return false;
    if (!typing || !doc.typing) {
      doc.history.push(doc.value);
      if (doc.history.length > 30) doc.history.shift();
    }
    doc.typing = typing;
    doc.dirty = true;
    doc.value = value;
    if (!typing) draft.value = value;
    update();
    return true;
  }
  draft.oninput = () => {
    change(draft.value,true);
    $('guide').textContent = t('Your edits stay in this tab. Try a tool or save the file.', 'Правки останутся в этой вкладке. Попробуй инструмент или сохрани файл.');
  };
  draft.onblur = () => {active().typing = false};
  $('undo').onclick = () => {
    const doc = active();
    doc.preview = doc.typing = false;
    draft.value = doc.value = doc.history.pop();
    update();
    $('guide').textContent = t('Last edit undone.', 'Последняя правка отменена.');
  };
  function transform(id) {
    const s = draft.value;
    const tail = s.endsWith('\n') ? '\n' : '';
    const lines = (tail ? s.slice(0,-1) : s).split('\n');
    let next, result;
    if (id === 'unique') {
      const unique = [...new Set(lines)];
      next = unique.join('\n') + tail;
      result = t('Repeated lines removed', 'Удалено повторов') + ' · ' + (lines.length - unique.length);
    } else if (id === 'sort') {
      next = lines.sort(new Intl.Collator(document.documentElement.lang).compare).join('\n') + tail;
      result = t('Sorted from A to Z.', 'Строки по алфавиту.');
    } else {
      next = s.replace(/[\u00a0\u2000-\u200a\u202f\u3000]/g,' ').replace(/[\u200b\ufeff]/g,'')
        .replace(/ {2,}/g,' ').replace(/[ \t]+$/gm,'').replace(/\n{3,}/g,'\n\n');
      result = t('Extra spacing removed.', 'Лишние пробелы убраны.');
    }
    const changed = change(next);
    $('guide').textContent = changed ? result : t('Already done. Try your own text.', 'Уже в порядке. Попробуй на своём тексте.');
    if (changed) {
      const link = document.createElement('a');
      link.href = '#install';
      link.textContent = t('Download for Mac ↓', 'Скачать для Mac ↓');
      $('guide').append('  ', link);
    }
  }
  for (const id of actions.slice(0,3)) $(id).onclick = () => transform(id);

  // Deliberately limited Markdown preview. No HTML, link or image loading.
  function render() {
    const output = $('preview');
    output.replaceChildren();
    for (const [index, line] of active().value.split('\n').entries()) {
      const heading = line.match(/^(#{1,3}) /);
      const paragraph = document.createElement(heading ? 'h' + (heading[1].length+1) : 'div');
      const task = line.match(/^[-*] \[([ xX])\] /);
      if (task) {
        const box = document.createElement('input');
        box.type = 'checkbox';
        box.checked = task[1] !== ' ';
        box.setAttribute('aria-label', line.slice(task[0].length));
        box.onchange = () => {
          const lines = active().value.split('\n');
          lines[index] = lines[index].replace(/\[[ xX]\]/, box.checked ? '[x]' : '[ ]');
          change(lines.join('\n'));
          $('guide').textContent = t('Choose Edit source to see the Markdown.', 'Нажми «Исходник», чтобы увидеть разметку.');
        };
        paragraph.append(box);
      }
      const body = task ? line.slice(task[0].length) : line.slice(heading?.[0].length || 0).replace(/^[-*] /,'• ');
      for (const part of (body || '\u00a0').split(/(\*\*[^*]+\*\*|`[^`]+`|\*[^*]+\*)/g)) {
        const marker = part.match(/^(\*\*|\*|`)/)?.[0];
        if (!marker || part.length <= marker.length*2 || !part.endsWith(marker)) paragraph.append(part);
        else {
          const el = document.createElement(marker==='**'?'strong':marker==='*'?'em':'code');
          el.textContent = part.slice(marker.length,-marker.length);
          paragraph.append(el);
        }
      }
      output.append(paragraph);
    }
  }
  $('format').onclick = () => {
    active().preview = !active().preview;
    if (active().preview) render();
    update();
    $('guide').textContent = file === 'note' ? noteHint()
      : t('Switch between plain text and Markdown preview.', 'Переключайся между текстом и просмотром Markdown.');
  };
  $('copy').onclick = async () => {
    try {
      await navigator.clipboard.writeText(active().value);
      $('guide').textContent = t('Source text copied.', 'Исходный текст скопирован.');
    } catch {
      active().preview = false;
      update();
      draft.select();
      $('guide').textContent = t('Copy the selected text manually.', 'Скопируй выделенный текст вручную.');
    }
  };
  $('save').onclick = () => {
    const a = document.createElement('a');
    a.href = URL.createObjectURL(new Blob([active().value],{type:'text/plain;charset=utf-8'}));
    a.download = file === 'list' ? 'packing.txt' : file === 'note' || active().preview ? 'note.md' : 'draft.txt';
    a.click();
    setTimeout(() => URL.revokeObjectURL(a.href),30000);
  };
  select(file);
  const demoLink = document.querySelector('.secondary');
  demoLink.hidden = false;
  demoLink.onclick = () => {
    select('note');
    (active().preview ? $('preview') : draft).focus({preventScroll:true});
  };
  document.querySelector('.trial').hidden = false;
})();
