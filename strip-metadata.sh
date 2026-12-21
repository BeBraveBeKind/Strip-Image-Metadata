#!/bin/zsh -f
# strip-metadata.sh: remove hidden metadata from files, in place.
#
# Runs as a Finder Quick Action (see README.md and install.sh) or from a
# terminal:
#
#   ./strip-metadata.sh FILE_OR_FOLDER...
#
# What it removes, by type:
#   Images (jpg png heic tif gif webp avif): EXIF, GPS, XMP, IPTC and PNG text,
#     such as "Made with Google AI". Keeps the color profile and the rotation
#     flag, so a picture looks the same afterward.
#   PDFs: the document info (author, program, title, dates) and XMP. exiftool
#     alone only hides PDF metadata: the old values stay in the file and can
#     be restored. So the file is then rewritten with qpdf.
#   Word, Excel, PowerPoint (docx xlsx pptx, plus templates and
#     macro-enabled files): document properties (author, last saved by,
#     company, manager, program, editing time, dates, custom properties).
#     Comment and tracked-change author names become "Author", the way
#     Office's own "remove personal information" does. Revision IDs,
#     tracked-change dates, the attached template's folder path and Excel's
#     saved folder path are removed. Comments and tracked changes themselves
#     are kept.
#   Videos (mov mp4 m4v): titles, GPS and device tags. Recording dates are
#     zeroed.
#   Anything else is skipped and named in the result.
#
# Left alone on purpose: signed PDFs and signed Office files (stripping
# would break the signature), and files that need a password to open.
#
# Locked files (Gamma exports often are) get unlocked. Folders are searched
# all the way down, leaving out hidden files and app or photo library
# packages. After stripping, each file is read back and any identifying tag
# still in it is reported. Run from a terminal, the result prints; run from
# Finder, it shows as a notification. Every run is logged to
# ~/Library/Logs/strip-metadata.log.
#
# Needs: brew install exiftool qpdf  (python3 for Office files; it comes
# with the Xcode command line tools that Homebrew installs)

export PATH=/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin
export LC_ALL=en_US.UTF-8

LOG=$HOME/Library/Logs/strip-metadata.log
IMAGE_EXT=(jpg jpeg png heic heif tif tiff gif webp avif)
VIDEO_EXT=(mov mp4 m4v)
OFFICE_EXT=(docx docm dotx dotm xlsx xlsm xltx xltm pptx pptm potx potm ppsx ppsm)
OLD_OFFICE_EXT=(doc dot xls xlt ppt pot pps)

# Tags that point to a person, device, place, program or date. Images,
# PDFs and videos are read back for these after stripping.
CHECK_TAGS=(
  -XMP:all -IPTC:all -GPS:all -MakerNotes:all -Keys:all -ItemList:all -UserData:all
  -IFD0:Make -IFD0:Model -IFD0:Software -IFD0:Artist -IFD0:Copyright
  -IFD0:ImageDescription -IFD0:ModifyDate -IFD0:HostComputer
  -ExifIFD:DateTimeOriginal -ExifIFD:CreateDate -ExifIFD:SerialNumber
  -ExifIFD:BodySerialNumber -ExifIFD:LensModel -ExifIFD:LensSerialNumber
  -ExifIFD:OwnerName -ExifIFD:UserComment
  -PNG:Author -PNG:Comment -PNG:Software -PNG:Title -PNG:Description
  -PNG:Copyright -PNG:CreationTime -PNG:Source
  -PDF:Author -PDF:Creator -PDF:Producer -PDF:Title -PDF:Subject
  -PDF:Keywords -PDF:CreateDate -PDF:ModifyDate
  -QuickTime:CreateDate -QuickTime:ModifyDate
)

typeset -a stripped flagged failed skipped
typeset -i skipped_in_folders=0
typeset -A seen
notify=0
[[ -t 1 ]] || notify=1

log() { print -r -- "$(date '+%Y-%m-%d %H:%M:%S')  $*" >> $LOG }

# Lists up to three names, then "+N more".
names() {
  local -a list=("$@")
  if (( $#list > 3 )); then
    print -r -- "${(j:, :)list[1,3]} +$(( $#list - 3 )) more"
  else
    print -r -- "${(j:, :)list}"
  fi
}

strip_image() {
  exiftool -q -q -overwrite_original -all= --ICC_Profile:all -tagsFromFile @ -Orientation "$1"
}

strip_video() {
  exiftool -q -q -overwrite_original -all= -time:all= "$1"
}

strip_pdf() {
  # exiftool clears the info and XMP but only appends that change to the
  # file. qpdf then writes the file out fresh, which drops the old values.
  # If exiftool can't write this PDF, qpdf still removes all but the date,
  # and the read-back check reports anything left.
  exiftool -q -q -overwrite_original -all:all= "$1"
  qpdf --warning-exit-0 --linearize --remove-info --remove-metadata --replace-input "$1"
}

strip_office() {
  office_tool strip "$1"
}

# Word, Excel and PowerPoint files are zip packages of XML parts. exiftool
# can read their properties but not write them, so this edits the parts
# directly. Modes:
#   precheck  exit 0 if it can be stripped, 4 if signed, 5 if it needs a
#             password or isn't a zip package
#   strip     rewrite the file without the metadata
#   check     print anything identifying that is still there
office_tool() {
  python3 -I - "$@" <<'PY'
import os, re, shutil, sys, tempfile, zipfile

mode, path = sys.argv[1], sys.argv[2]

EMPTY_CORE = (
    b'<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\r\n'
    b'<cp:coreProperties xmlns:cp="http://schemas.openxmlformats.org/package/2006/metadata/core-properties"'
    b' xmlns:dc="http://purl.org/dc/elements/1.1/" xmlns:dcterms="http://purl.org/dc/terms/"'
    b' xmlns:dcmitype="http://purl.org/dc/dcmitype/" xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance"/>')
EMPTY_CUSTOM = (
    b'<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\r\n'
    b'<Properties xmlns="http://schemas.openxmlformats.org/officeDocument/2006/custom-properties"'
    b' xmlns:vt="http://schemas.openxmlformats.org/officeDocument/2006/docPropsVTypes"/>')

# Elements of docProps/app.xml that name a person, company, program or path.
APP_FIELDS = rb'(?:\w+:)?(?:Company|Manager|Template|HyperlinkBase|TotalTime|Application|AppVersion)'
APP_RE = re.compile(rb'<(' + APP_FIELDS + rb')\b[^>]*?(?:/>|>.*?</\1\s*>)', re.S)

# A start tag, allowing ">" inside quoted attribute values.
TAG = re.compile(rb'<([A-Za-z_][\w.:-]*)((?:[^>"\']|"[^"]*"|\'[^\']*\')*)>')
RSID = re.compile(rb'\s+w:rsid\w*\s*=\s*(?:"[^"]*"|\'[^\']*\')')

# Attribute rules: new value, or None to remove the attribute.
WORD_ATTRS = {
    b'w:author': b'Author', b'w:initials': b'A', b'w:date': None,
    b'w16cex:dateUtc': None,
    b'w15:author': b'Author', b'w15:userId': b'Author', b'w15:providerId': b'None',
}
# (part name prefix, element name) -> attribute rules
ELEMENT_ATTRS = {
    ('ppt/commentAuthors.xml', b'p:cmAuthor'): {b'name': b'Author', b'initials': b'A'},
    ('ppt/commentAuthors.xml', b'p15:presenceInfo'): {b'userId': b'Author', b'providerId': b'None'},
    ('ppt/authors.xml', b'p188:author'): {b'name': b'Author', b'initials': b'A',
                                          b'userId': b'Author', b'providerId': b'None'},
    ('ppt/comments/', b'p:cm'): {b'dt': None},
    ('xl/persons/', b'person'): {b'displayName': b'Author', b'userId': b'Author', b'providerId': b'None'},
    ('xl/workbook.xml', b'x15ac:absPath'): {b'url': b''},
    ('xl/revisions/', b'header'): {b'userName': b'Author'},
    ('xl/revisions/', b'userInfo'): {b'name': b'Author'},
}

# Folder paths that give away a user name or a machine's layout.
LOCAL_PATH = re.compile(rb'file:///|/Users/[^/"<>]+/|[A-Za-z]:[\\/]Users[\\/]', re.I)
# An external link target that is a file path (file:, C:\, \\server, /folder)
# rather than a web address.
EXTERNAL_FILE = re.compile(rb'Target\s*=\s*"(?:file:|[A-Za-z]:[\\/]|\\\\|/)', re.I)


def set_attrs(tag, rules):
    for attr, value in rules.items():
        if attr not in tag:
            continue
        pattern = re.compile(rb'(\s+)' + re.escape(attr) + rb'\s*=\s*(?:"[^"]*"|\'[^\']*\')')
        if value is None:
            tag = pattern.sub(b'', tag)
        else:
            tag = pattern.sub(lambda m: m.group(1) + attr + b'="' + value + b'"', tag)
    return tag


def part_targets(z):
    """Where the core, app and custom property parts live, from _rels/.rels."""
    found = {'core': set(), 'app': set(), 'custom': set()}
    try:
        rels = z.read('_rels/.rels')
    except KeyError:
        rels = b''
    for m in TAG.finditer(rels):
        attrs = m.group(2)
        t = re.search(rb'Type\s*=\s*"([^"]*)"', attrs)
        target = re.search(rb'Target\s*=\s*"([^"]*)"', attrs)
        if not (t and target):
            continue
        name = target.group(1).decode('utf-8', 'replace').lstrip('/')
        kind = t.group(1)
        if kind.endswith(b'/metadata/core-properties'):
            found['core'].add(name)
        elif kind.endswith(b'/extended-properties'):
            found['app'].add(name)
        elif kind.endswith(b'/custom-properties'):
            found['custom'].add(name)
    found['core'].add('docProps/core.xml')
    found['app'].add('docProps/app.xml')
    found['custom'].add('docProps/custom.xml')
    return found


def clean(name, data, targets):
    if name in targets['core']:
        return EMPTY_CORE
    if name in targets['custom']:
        return EMPTY_CUSTOM
    if name in targets['app']:
        return APP_RE.sub(b'', data)
    if not name.endswith(('.xml', '.rels')):
        return data

    if name.startswith('word/'):
        def word_tag(m):
            tag = m.group(0)
            if b'w:rsid' in tag:
                tag = RSID.sub(b'', tag)
            return set_attrs(tag, WORD_ATTRS)
        data = TAG.sub(word_tag, data)
        if name == 'word/settings.xml':
            data = re.sub(rb'<w:rsids\s*/>|<w:rsids>.*?</w:rsids>', b'', data, flags=re.S)

    for (prefix, element), rules in ELEMENT_ATTRS.items():
        if name.startswith(prefix) and b'<' + element in data:
            data = TAG.sub(lambda m: set_attrs(m.group(0), rules) if m.group(1) == element else m.group(0), data)

    if re.match(r'xl/comments\d*\.xml$', name):
        data = re.sub(rb'<author>[^<]*</author>', b'<author>Author</author>', data)

    if name.endswith('.rels'):
        # The attached template's full path, e.g. C:\Users\name\...\Normal.dotm
        def template_rel(m):
            tag = m.group(0)
            if b'/attachedTemplate"' not in tag:
                return tag
            target = re.search(rb'Target\s*=\s*"([^"]*)"', tag)
            if not target:
                return tag
            base = re.split(rb'[\\/]', target.group(1))[-1]
            return tag.replace(target.group(0), b'Target="' + base + b'"')
        data = TAG.sub(template_rel, data)
    return data


def problems(z):
    """Anything identifying still in an open package."""
    targets = part_targets(z)
    names = set(z.namelist())
    found = []
    for name in sorted(names):
        if not name.endswith(('.xml', '.rels')):
            continue
        data = z.read(name)
        if name in targets['core']:
            if len(re.findall(rb'<(?![?/!])[\w:]+', data)) > 1:
                found.append(f'{name}: document properties')
        elif name in targets['app']:
            for m in APP_RE.finditer(data):
                found.append(f'{name}: {m.group(1).decode()}')
        elif name in targets['custom']:
            if b'<property' in data:
                found.append(f'{name}: custom properties')
        if name.startswith('word/'):
            for attr in (b'w:author', b'w15:author'):
                for m in re.finditer(rb'\s' + attr + rb'\s*=\s*"([^"]*)"', data):
                    if m.group(1) != b'Author':
                        found.append(f'{name}: a comment or change author name')
                        break
        if name.startswith(('ppt/commentAuthors', 'ppt/authors', 'xl/persons/')):
            for m in re.finditer(rb'\s(?:name|displayName)\s*=\s*"([^"]*)"', data):
                if m.group(1) != b'Author':
                    found.append(f'{name}: a comment author name')
                    break
        if re.match(r'xl/comments\d*\.xml$', name):
            if re.search(rb'<author>(?!Author</author>)', data):
                found.append(f'{name}: a comment author name')
        if name == 'xl/workbook.xml' and re.search(rb'<x15ac:absPath[^>]*\surl\s*=\s*"[^"]+"', data):
            found.append(f'{name}: the folder the workbook was saved in')
        if name.endswith('.rels'):
            for m in TAG.finditer(data):
                tag = m.group(0)
                if b'TargetMode="External"' in tag and EXTERNAL_FILE.search(tag):
                    found.append(f'{name}: a link to a file on another computer (kept so the link works)')
                    break
        elif name in ('word/settings.xml', 'xl/workbook.xml') and LOCAL_PATH.search(data):
            found.append(f'{name}: a path to a file on someone\'s computer')
    return found


def main():
    with open(path, 'rb') as fh:
        head = fh.read(8)
    if head.startswith(b'\xd0\xcf\x11\xe0'):
        return 5   # password-protected, or the old binary format renamed
    if not zipfile.is_zipfile(path):
        return 5
    with zipfile.ZipFile(path) as z:
        infos = z.infolist()
        if any(i.filename.startswith('_xmlsignatures/') for i in infos):
            return 4
        if mode == 'precheck':
            return 0
        if mode == 'check':
            for line in problems(z):
                print(line)
            return 0
        targets = part_targets(z)
        fd, tmp = tempfile.mkstemp(prefix='.strip-', suffix='.tmp', dir=os.path.dirname(path) or '.')
        try:
            with os.fdopen(fd, 'wb') as fh, zipfile.ZipFile(fh, 'w') as out:
                for info in infos:
                    data = clean(info.filename, z.read(info), targets)
                    # A fixed date and no extra fields: the zip entries
                    # carry no time stamps or owner IDs.
                    zi = zipfile.ZipInfo(info.filename, date_time=(1980, 1, 1, 0, 0, 0))
                    zi.compress_type = info.compress_type if info.compress_type in (
                        zipfile.ZIP_STORED, zipfile.ZIP_DEFLATED) else zipfile.ZIP_DEFLATED
                    zi.create_system = 0
                    zi.external_attr = 0
                    out.writestr(zi, data)
            shutil.copymode(path, tmp)
            os.replace(tmp, path)
        except BaseException:
            if os.path.exists(tmp):
                os.unlink(tmp)
            raise
    return 0


sys.exit(main())
PY
}

leftovers() {
  if [[ $2 == office ]]; then
    office_tool check "$1" 2>&1
  else
    exiftool -q -q -a -s -G1 $CHECK_TAGS "$1" 2>/dev/null | grep -v ': 0000:00:00 00:00:00$'
  fi
}

# $1 = path, $2 = "named" (selected directly) or "folder" (found in a folder)
process() {
  local f=${1:A} name=${1:t} ext=${1:e:l} kind out left
  local -i rc

  [[ -n ${seen[$f]-} ]] && return
  seen[$f]=1

  if (( ${IMAGE_EXT[(Ie)$ext]} )); then kind=image
  elif [[ $ext == pdf ]]; then kind=pdf
  elif (( ${OFFICE_EXT[(Ie)$ext]} )); then kind=office
  elif (( ${VIDEO_EXT[(Ie)$ext]} )); then kind=video
  elif (( ${OLD_OFFICE_EXT[(Ie)$ext]} )); then
    skipped+=("$name (old Office format: save it as .${ext[1,3]}x first)")
    log "SKIP     $f  (old Office format)"
    return
  else
    if [[ $2 == named ]]; then
      skipped+=("$name (not a supported type)")
      log "SKIP     $f  (not a supported type)"
    else
      (( skipped_in_folders++ ))
    fi
    return
  fi

  if [[ $kind == pdf ]]; then
    if (( ! $+commands[qpdf] )); then
      failed+=("$name (qpdf is missing: brew install qpdf)")
      log "FAIL     $f  (qpdf is missing)"
      return
    fi
    qpdf --requires-password "$f" >/dev/null 2>&1
    if (( $? == 0 )); then
      skipped+=("$name (needs a password to open)")
      log "SKIP     $f  (needs a password to open)"
      return
    fi
    if qpdf --json=2 --json-key=qpdf --json-stream-data=none "$f" 2>/dev/null | grep -q '"/ByteRange"'; then
      skipped+=("$name (signed; stripping would break the signature)")
      log "SKIP     $f  (signed PDF)"
      return
    fi
  fi

  if [[ $kind == office ]]; then
    if (( ! $+commands[python3] )); then
      failed+=("$name (python3 is missing: xcode-select --install)")
      log "FAIL     $f  (python3 is missing)"
      return
    fi
    office_tool precheck "$f" >/dev/null 2>&1
    rc=$?
    if (( rc == 4 )); then
      skipped+=("$name (signed; stripping would break the signature)")
      log "SKIP     $f  (signed Office file)"
      return
    elif (( rc == 5 )); then
      skipped+=("$name (needs a password to open, or isn't really a .$ext)")
      log "SKIP     $f  (password-protected or not a zip package)"
      return
    fi
  fi

  # Gamma and some other tools save locked files.
  [[ $(stat -f %Sf "$f") == *uchg* ]] && chflags nouchg "$f"

  out=$(strip_$kind "$f" 2>&1)
  rc=$?

  # The "where from" download address Finder shows in Get Info.
  xattr -d com.apple.metadata:kMDItemWhereFroms "$f" 2>/dev/null

  if (( rc != 0 )); then
    failed+=("$name")
    log "FAIL     $f"
    [[ -n $out ]] && log "         ${out//$'\n'/$'\n'         }"
    return
  fi

  left=$(leftovers "$f" $kind)
  if [[ -n $left ]]; then
    flagged+=("$name")
    log "CHECK    $f  (still in the file:)"
    log "         ${left//$'\n'/$'\n'         }"
  else
    stripped+=("$name")
    log "OK       $f"
  fi
}

report() {
  local headline body
  local -a lines

  if (( $#stripped == 1 )); then headline="Stripped 1 file"
  elif (( $#stripped > 1 )); then headline="Stripped $#stripped files"
  else headline="Nothing was stripped"
  fi

  (( $#failed ))  && lines+=("Failed: $(names $failed). See ~/Library/Logs/strip-metadata.log")
  (( $#flagged )) && lines+=("Some metadata remains in: $(names $flagged). See ~/Library/Logs/strip-metadata.log")
  (( $#skipped )) && lines+=("Skipped: $(names $skipped)")
  if (( skipped_in_folders )) && (( $#stripped == 0 )); then
    lines+=("$skipped_in_folders file(s) in the folder aren't a supported type")
  fi
  (( $#lines )) || lines=("Checked: no identifying metadata left.")
  body=${(F)lines}

  log "RESULT   $headline. ${(j: :)lines}"

  if (( notify )); then
    osascript -e 'on run argv' \
              -e 'display notification (item 2 of argv) with title "Strip Metadata" subtitle (item 1 of argv)' \
              -e 'end run' "$headline" "$body" >/dev/null 2>&1
  fi
  print -r -- "$headline"
  print -r -- "$body"
}

# --- main ---------------------------------------------------------------

if (( $# == 0 )); then
  print -u2 "Usage: ${0:t} FILE_OR_FOLDER..."
  exit 64
fi

if [[ -f $LOG ]] && (( $(stat -f %z $LOG) > 512000 )); then
  mv -f $LOG $LOG.old
fi
log "RUN      $# item(s)"

if (( ! $+commands[exiftool] )); then
  failed+=("exiftool is missing: brew install exiftool")
  report
  exit 1
fi

for arg in "$@"; do
  if [[ -d $arg ]]; then
    find "$arg" -mindepth 1 \
      \( -type d \( -name '.*' -o -name '*.app' -o -name '*.bundle' -o -name '*.framework' \
                    -o -name '*.photoslibrary' -o -name '*.photolibrary' -o -name '*.aplibrary' \
                    -o -name '*.fcpbundle' -o -name '*.imovielibrary' -o -name '*.lrlibrary' \
                    -o -name '*.lrdata' -o -name '*.pkg' \) -prune \) \
      -o \( -type f ! -name '.*' ! -name '~$*' -print0 \) |
    while IFS= read -r -d '' p; do
      process "$p" folder </dev/null
    done
  elif [[ -f $arg ]]; then
    process "$arg" named </dev/null
  else
    skipped+=("${arg:t} (not found)")
  fi
done

report
(( $#failed == 0 && $#flagged == 0 ))
