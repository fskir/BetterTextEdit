"""Validate the translation table and package native macOS localizations."""
from pathlib import Path
import plistlib
import re
import sys

def catalog():
    rows = (Path(__file__).resolve().parents[1]/'locales/ui.txt').read_text().splitlines()
    langs = rows[0].split('|')
    strings = {}
    for number, row in enumerate(rows[1:], 2):
        fields = row.split('|')
        if len(fields)!=len(langs) or any(not v.strip() for v in fields) or fields[0] in strings:
            raise ValueError(f'Invalid translation row {number}')
        for value in fields:
            if re.findall('%(?:lu|@|.)', value)!=re.findall('%(?:lu|@|.)',fields[0]):
                raise ValueError(f'Format mismatch in row {number}')
        strings[fields[0]]=fields
    for key in ['Word Count','Find','Go to Line','Settings','Smart Clean']:
        strings[key+'…']=[v+'…' for v in strings[key]]
    for key in ['Alphabetical','Numeric']:
        strings[key+' ↓']=[v.replace('↑','↓') for v in strings[key+' ↑']]
    strings['Metadata']=[v.rstrip('…') for v in strings['Metadata…']]
    strings['Wrap lines']=['Wrap lines']+strings['Wrap Lines'][1:]
    strings['Default metadata']=['Default metadata']+strings['Default Metadata'][1:]
    strings['Duplicate copy'][0]='Duplicate'
    return {lang:{k:v[i] for k,v in strings.items()} for i,lang in enumerate(langs)}

if __name__=='__main__':
    for lang, table in catalog().items():
        folder = Path(sys.argv[1])/(lang+'.lproj')
        folder.mkdir(exist_ok=True,parents=True)
        for name, entries in [('Localizable',table),('InfoPlist',{'Plain Text':table['Plain Text']})]:
            (folder/(name+'.strings')).write_bytes(plistlib.dumps(entries,fmt=plistlib.FMT_BINARY))
    print(len(table),'strings per language')
