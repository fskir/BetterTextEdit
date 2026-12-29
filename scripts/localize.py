"""Validate the translation table and package native macOS localizations."""
from pathlib import Path
import plistlib
import re
import sys

def catalog():
    rows = (Path(__file__).resolve().parents[1]/'locales/ui.txt').read_text().splitlines()
    langs = rows[0].split('|')
    if langs != ['en','ru','es','fr','de','it','pt-BR','zh-Hans','ja','ko']:
        raise ValueError('Translation columns must match the language selector')
    strings = {}
    for number, row in enumerate(rows[1:], 2):
        fields = row.split('|')
        if len(fields)!=len(langs) or any(not v.strip() for v in fields) or fields[0] in strings:
            raise ValueError(f'Invalid translation row {number}')
        for value in fields:
            if re.findall('%(?:lu|@|.)', value)!=re.findall('%(?:lu|@|.)',fields[0]):
                raise ValueError(f'Format mismatch in row {number}')
        strings[fields[0]]=fields
    for key in ['Word Count','Find','Go to Line','Settings','Smart Clean','Compare']:
        strings[key+'…']=[v+'…' for v in strings[key]]
    for key in ['Alphabetical','Numeric']:
        strings[key+' ↓']=[v.replace('↑','↓') for v in strings[key+' ↑']]
    strings['Metadata']=[v.rstrip('…') for v in strings['Metadata…']]
    strings['Wrap lines']=['Wrap lines']+strings['Wrap Lines'][1:]
    strings['Default metadata']=['Default metadata']+strings['Default Metadata'][1:]
    strings['Replace action'][0]='Replace'
    strings['Duplicate copy'][0]='Duplicate'
    sources = (Path(__file__).resolve().parents[1]/'native').glob('*')
    requested = {k for p in sources if p.suffix in ('.m','.inc') for k in re.findall(r'CTLocalized\(@"([^"]+)"',p.read_text())}
    if missing := requested - strings.keys():
        raise ValueError(f'Missing translations: {sorted(missing)}')
    return {lang:{k:v[i] for k,v in strings.items()} for i,lang in enumerate(langs)}

if __name__=='__main__':
    for lang, table in catalog().items():
        folder = Path(sys.argv[1])/(lang+'.lproj')
        folder.mkdir(exist_ok=True,parents=True)
        for name, entries in [('Localizable',table),('InfoPlist',{k:table[k] for k in ('Plain Text','Text Source','Open as Text','New Text File Here','Open in BetterTextEdit','Merge Text Files','Open Folder as Tabs','Quick Edit','New Document from Text')})]:
            (folder/(name+'.strings')).write_bytes(plistlib.dumps(entries,fmt=plistlib.FMT_BINARY))
    print(len(table),'strings per language')
