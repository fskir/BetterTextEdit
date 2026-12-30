"""Render the GitHub Pages site with Python 3. Run with --check to detect stale output."""
import argparse
import hashlib
import html
import json
from pathlib import Path
import re
import struct

HERE = Path(__file__).resolve().parent
DOCS = HERE.parents[1] / 'docs'
BASE = 'https://fskir.github.io/BetterTextEdit/'
SOURCE = (DOCS / 'languages.js').read_text(encoding='utf-8')
TEMPLATE = (HERE / 'index.html.in').read_text(encoding='utf-8')


def read_const(key):
    start = SOURCE.index('const ' + key + ' = ') + len('const ' + key + ' = ')
    return json.JSONDecoder().raw_decode(SOURCE, start)[0]


locales = read_const('siteLocales')
info = read_const('pageInfo')
translations = read_const('siteTranslations')
assert list(info) == ['en', 'ru', *locales]
assert all(len(row) == len(locales) and all(row) for row in translations.values())
names = dict(re.findall(r'<option value="([^"]+)">([^<]+)</option>', TEMPLATE))
assert names.keys() == info.keys()
paths = {lang: '' if lang == 'en' else lang + '/' for lang in info}


def metadata(lang, body):
    url = BASE + paths[lang]
    page = info[lang]
    title = html.escape(page['title'])
    description = html.escape(page['description'])
    og = dict(title=title, description=description, url=url, type='website',
              locale=page['locale'], image=BASE + 'images/share.jpg')
    og.update({'image:alt': html.escape(page['alt']), 'image:width': 1200, 'image:height': 630})
    tags = [f'<title>{title}</title>', f'<meta name="description" content="{description}">',
            f'<link rel="canonical" href="{url}">']
    for code, path in [*paths.items(), ('x-default', '')]:
        tags.append(f'<link rel="alternate" hreflang="{code}" href="{BASE}{path}">')
    tags.extend(f'<meta property="og:{key}" content="{value}">' for key, value in og.items())
    tags.append('<meta name="twitter:card" content="summary_large_image">')
    download = re.search(r'class="primary" href="(https://[^"]+\.dmg)"', body)[1]
    version = re.search(r'/download/v([\d.]+)/', download)[1]
    app = {
        '@context': 'https://schema.org', '@type': 'SoftwareApplication', '@id': BASE + '#software',
        'name': 'BetterTextEdit', 'url': BASE, 'description': page['description'],
        'softwareVersion': version, 'operatingSystem': 'macOS 26+',
        'processorRequirements': 'Apple silicon', 'applicationCategory': 'UtilitiesApplication',
        'isAccessibleForFree': True, 'offers': {'@type': 'Offer', 'price': 0, 'url': url + '#install'},
        'downloadUrl': download, 'inLanguage': list(info), 'image': og['image'],
        'author': {'@type': 'Person', 'name': 'Kirill Grablin', 'url': 'https://github.com/fskir'},
    }
    faq = {'@context': 'https://schema.org', '@type': 'FAQPage', 'mainEntity': []}
    section = body.split('id="faq">')[1].split('</section>')[0]
    for q, a in re.findall(r'<details><summary[^>]*>([^<]+)</summary>\s*<p[^>]*>([^<]+)</p>', section):
        faq['mainEntity'].append({'@type': 'Question', 'name': html.unescape(q),
                                  'acceptedAnswer': {'@type': 'Answer', 'text': html.unescape(a)}})
    assert len(faq['mainEntity']) == section.count('<details>') > 0
    for key, data in [('software', app), ('questions', faq)]:
        payload = json.dumps(data, ensure_ascii=False).replace('<', r'\u003c')
        tags.append(f'<script id="{key}" type="application/ld+json">{payload}</script>')
    return '\n'.join(tags)


def render(lang):
    prefix = '' if lang == 'en' else '../'

    def translate(en, ru):
        if lang == 'en':
            return en
        return ru if lang == 'ru' else translations[en][locales.index(lang)]

    # The original English keys let the in-memory editor switch languages without a reload.
    def text(match):
        attr, ru, tail, en = match.groups()
        value = translate(html.unescape(en), html.unescape(ru))
        key = '' if lang == 'en' else ' data-en="' + html.escape(html.unescape(en)) + '"'
        return attr + key + tail + html.escape(value, quote=False)

    def label(match):
        attr, en, key, ru = match.groups()
        value = translate(html.unescape(en), html.unescape(ru))
        original = '' if lang == 'en' else f' data-en="{en}"'
        return f'{attr}="{html.escape(value)}" {key}="{ru}"{original}'

    body = re.sub(r'(data-ru="([^"]+)")([^>]*>)([^<]+)', text, TEMPLATE)
    body = re.sub(r'(aria-label|alt)="([^"]+)" (data-label|data-alt)="([^"]+)"', label, body)
    body = body.replace('{{lang}}', lang).replace(f'value="{lang}"', f'value="{lang}" selected')
    links = [f'<a lang="{code}" hreflang="{code}" href="{prefix}{path or "./"}">{names[code]}</a>'
             for code, path in paths.items()]
    body = body.replace('{{links}}', ' '.join(links))
    for slide in ['markdown', 'source', 'settings']:
        name = f'images/2.0/{lang}/{slide}.png'
        with (DOCS / name).open('rb') as png:
            width, height = struct.unpack('>II', png.read(24)[16:])
        body = body.replace(f'images/2.0/en/{slide}.png', name)
        body = body.replace(f'src="{name}"', f'src="{name}" width="{width}" height="{height}"')
    for file in ['style.css', 'languages.js', 'site.js', 'editor.js']:
        digest = hashlib.sha256((DOCS / file).read_bytes()).hexdigest()[:10]
        body = body.replace(file + '?v={{hash}}', file + '?v=' + digest)
    body = re.sub(r'((?:href|src)=")(?=images/|fonts/|style\.css|languages\.js|site\.js|editor\.js|memory\.csv|performance-)', r'\1' + prefix, body)
    return body.replace('{{head}}', metadata(lang, body))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--check', action='store_true')
    args = parser.parse_args()
    pages = {DOCS / path / 'index.html': render(lang) for lang, path in paths.items()}
    urls = ''.join(f'  <url><loc>{BASE}{path}</loc></url>\n' for path in paths.values())
    pages[DOCS / 'sitemap.xml'] = ('<?xml version="1.0" encoding="UTF-8"?>\n'
                                   '<urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">\n'
                                   + urls + '</urlset>\n')
    for file, content in pages.items():
        if file.exists() and file.read_text(encoding='utf-8') == content:
            continue
        if args.check:
            raise SystemExit(f'Out of date: {file}')
        file.parent.mkdir(exist_ok=True)
        file.write_text(content, encoding='utf-8')


if __name__ == '__main__':
    main()
