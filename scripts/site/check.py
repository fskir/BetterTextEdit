"""Regression checks for generated Pages files. Requires Playwright and system Chrome."""
import argparse
import functools
import json
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from tempfile import TemporaryDirectory
from threading import Thread
from xml.etree import ElementTree

from playwright.sync_api import sync_playwright

DOCS = Path(__file__).resolve().parents[2] / 'docs'
BASE = 'https://fskir.github.io/BetterTextEdit/'
LANGS = 'en ru es fr de it pt-BR zh-Hans ja ko'.split()
PATHS = {code: '' if code == 'en' else f'{code}/' for code in LANGS}


class Handler(SimpleHTTPRequestHandler):
    def log_message(self, *args):
        pass


def inspect(page, code):
    assert page.locator('html').get_attribute('lang') == code
    assert page.locator('#lang').input_value() == code
    url = BASE + PATHS[code]
    assert page.locator('link[rel=canonical]').get_attribute('href') == url
    assert page.locator('meta[property="og:url"]').get_attribute('content') == url
    assert page.locator('meta[property="og:title"]').get_attribute('content') == page.title()
    assert all(word in page.title() for word in ['BetterTextEdit', 'Mac', 'Markdown', 'TXT'])
    description = page.locator('meta[name=description]').get_attribute('content')
    assert page.locator('meta[property="og:description"]').get_attribute('content') == description
    assert page.locator('h1').count() == 1
    assert 'Markdown' in page.locator('.hero p').text_content()
    app, faq = map(json.loads, page.locator('script[type="application/ld+json"]').all_text_contents())
    assert app['offers']['url'] == url + '#install' and app['offers']['price'] == 0
    assert app['downloadUrl'] == page.locator('.packages .primary').get_attribute('href')
    assert app['description'] == description
    pairs = [(item['name'], item['acceptedAnswer']['text']) for item in faq['mainEntity']]
    assert len(pairs) == 10
    assert pairs == list(zip(page.locator('.faq summary').all_text_contents(),
                             page.locator('.faq details p').all_text_contents()))
    assert page.locator('.stage img').count() == 3
    assert all('/' + code + '/' in path for path in page.locator('.stage img').evaluate_all('a=>a.map(i=>i.src)'))
    assert not page.evaluate("""() => [...document.querySelectorAll('a[href^="#"]')]
        .some(a=>!document.getElementById(a.hash.slice(1)))""")
    assert page.locator('#install .primary').is_visible()
    return page.title(), description, page.locator('.hero p').text_content(), pairs


def run(browser, base, screenshots):
    errors = []
    expected = {}
    alternates = {code: BASE + path for code, path in PATHS.items()}
    assert [e.text for e in ElementTree.parse(DOCS / 'sitemap.xml').iterfind('.//{*}loc')] == list(alternates.values())
    for js in [False, True]:
        for code, path in PATHS.items():
            print('Testing', code, 'JS' if js else 'HTML', flush=True)
            page = browser.new_page(java_script_enabled=js, locale='ru-RU' if code == 'en' else 'en-US',
                                    color_scheme='light', viewport={'width': 390, 'height': 844}, reduced_motion='reduce')
            requests = []
            page.on('pageerror', lambda error: errors.append(str(error)))
            page.on('request', lambda request: requests.append(request.url))
            page.on('response', lambda response: errors.append(response.url) if response.status >= 400 else None)
            page.set_default_timeout(3500)
            page.goto(base + path)
            values = inspect(page, code)
            assert page.locator('link[hreflang]').evaluate_all(
                'els=>Object.fromEntries(els.map(e=>[e.hreflang,e.href]))') == {**alternates, 'x-default': BASE}
            if not js:
                expected[code] = values
                assert page.locator('.languages a').evaluate_all('els=>els.map(e=>e.href)') == [
                    base + route for route in PATHS.values()]
                assert not page.locator('#demo').is_visible()
                page.close()
                continue
            assert values == expected[code]
            assert len([r for r in requests if r.endswith('/lake.webp')]) == 1, requests
            assert page.locator('#demo').is_visible()
            page.evaluate('document.fonts.ready')
            for width in (320, 375, 428, 768, 980, 981, 1140, 1141, 1280, 1536):
                page.set_viewport_size({'width': width, 'height': 900})
                assert page.evaluate('document.documentElement.scrollWidth <= innerWidth'), (code, width)
                assert page.locator('#toggle').is_visible() == (width <= 980)
                assert page.locator('#menu').is_visible() == (width > 980)
                if screenshots and width in (375, 428, 768, 1280, 1536):
                    page.screenshot(path=screenshots / f'{code}-{width}.png')
            page.set_viewport_size({'width': 375, 'height': 800})
            page.click('#toggle')
            assert page.locator('#menu').is_visible()
            page.keyboard.press('Escape')
            assert not page.locator('#menu').is_visible()
            page.click('#theme')
            page.wait_for_selector('html.dark')
            page.locator('.faq summary').first.click()
            assert page.locator('.faq details[open]').count() == 1
            for view in ('markdown', 'source', 'settings'):
                page.click(f'[data-view="{view}"]')
                page.locator('.stage a:visible img').evaluate('img=>img.decode()')
                assert page.locator('.stage a:visible').get_attribute('href').endswith('/' + view + '.png')
            assert not [r for r in requests if '/images/2.0/' in r and '/' + code + '/' not in r], requests
            assert len([r for r in requests if r.endswith('/markdown.png')]) == 1, requests
            page.evaluate("document.querySelectorAll('details').forEach(el=>el.open=true)")
            for size in [320, 768, 981]:
                page.set_viewport_size({'width': size, 'height': 800})
                assert page.evaluate('document.documentElement.scrollWidth <= innerWidth'), (code, size, 'details')
            page.evaluate("document.querySelectorAll('details').forEach(el=>el.open=false)")
            page.locator('.faq summary').first.click()
            page.set_viewport_size({'width': 375, 'height': 800})
            page.click('[data-file=note]')
            page.locator('#preview input[type=checkbox]').first.click()
            page.click('#format')
            assert '- [ ]' in page.input_value('#draft') and '- [x]' not in page.input_value('#draft')
            page.click('#undo')
            assert '- [x]' in page.input_value('#draft')
            page.click('[data-file=list]')
            original = page.input_value('#draft')
            page.click('#unique')
            assert len(page.input_value('#draft')) < len(original)
            page.click('#undo')
            assert page.input_value('#draft') == original
            page.click('[data-file=own]')
            page.fill('#draft', 'b  b\na\na')
            for action, output in [('clean', 'b b\na\na'), ('sort', 'a\na\nb b'), ('unique', 'a\nb b')]:
                page.click('#' + action)
                assert page.input_value('#draft') == output
            page.fill('#draft', '')
            assert not page.locator('#save').is_enabled()
            page.focus('#theme')
            draft = 'Проверка\n# abc <b>茶</b>\n- [ ] Task'
            page.fill('#draft', draft)
            page.click('#format')
            assert page.locator('#preview b').count() == 0
            page.click('#format')
            target = LANGS[(LANGS.index(code) + 1) % len(LANGS)]
            page.select_option('#lang', target)
            assert page.url == base + PATHS[target]
            assert page.locator('html.dark').count() == 1
            assert page.locator('[data-view=settings]').get_attribute('aria-pressed') == 'true'
            assert inspect(page, target) == expected[target]
            assert page.input_value('#draft') == draft
            assert page.locator('.memory a[download]').evaluate_all('els=>els.map(a=>a.href)') == [
                base + 'memory.csv?v=200100', base + 'performance-100.json']
            page.go_back()
            assert inspect(page, code) == expected[code]
            page.go_forward()
            assert page.input_value('#draft') == draft
            assert page.locator('.faq details[open]').count() == 1
            with page.expect_download() as result:
                page.click('#save')
            assert result.value.path().read_text() == draft
            page.click('#undo')
            assert page.input_value('#draft') == ''
            assert page.evaluate('document.documentElement.scrollWidth <= innerWidth')
            page.reload()
            assert inspect(page, target) == expected[target]
            page.close()
    assert not errors, errors
    print('PASS: 10 static pages, 10 interactive pages, 100 responsive layouts')


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--screenshots', type=Path)
    args = parser.parse_args()
    with TemporaryDirectory() as root, sync_playwright() as p:
        (Path(root) / 'BetterTextEdit').symlink_to(DOCS, target_is_directory=True)
        with ThreadingHTTPServer(('127.0.0.1', 0), functools.partial(Handler, directory=root)) as server:
            Thread(target=server.serve_forever, daemon=True).start()
            chrome = p.chromium.launch(channel='chrome', chromium_sandbox=True)
            try:
                run(chrome, f'http://127.0.0.1:{server.server_port}/BetterTextEdit/', args.screenshots)
            finally:
                chrome.close()
                server.shutdown()
