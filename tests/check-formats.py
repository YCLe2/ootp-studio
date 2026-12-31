"""%s in an NSString format reads the bytes in the Mac's old system encoding, so Korean text and accented names come out
broken: every C string goes in as %@ through S() or @()."""
import pathlib, re, sys
call = re.compile(r'(?:stringWithFormat|appendFormat|initWithFormat|predicateWithFormat|raise:\w+ format):\s*(?:[^;@"]*\?\s*)?((?:@?"(?:[^"\\]|\\.)*"\s*)+)')
bad = []
for path in sorted(p for ext in ('*.m', '*.h') for p in pathlib.Path('src').rglob(ext)):
    text = path.read_text()
    for m in call.finditer(text):
        if re.search(r'%[-0-9.*]*s', m.group(1).replace('%%', '')): bad.append(f'{path}:{text.count(chr(10), 0, m.start()) + 1}')
if bad: sys.exit('FAIL C strings formatted with %s in an NSString: ' + ' '.join(bad))
print('PASS no C string is formatted with %s in an NSString')
