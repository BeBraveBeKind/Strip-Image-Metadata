# Strip Metadata - macOS Quick Action

Right-click files or folders in Finder to remove hidden metadata from images, PDFs, Word, Excel and PowerPoint files, and videos.

## Why?

Files carry more than what you see. AI image tools add tags like "Credit: Made with Google AI" or "Content Creator: Created using Generative AI". Phone photos carry GPS coordinates and the camera model. PDFs name the program that made them. Office files keep the author, the last person to save them, the company, total editing time and the names of everyone who left a comment. Strip it before you post or send.

## What it removes

| File type | Removed | Kept |
|---|---|---|
| Images: jpg, png, heic, tif, gif, webp, avif | EXIF, GPS, XMP, IPTC, PNG text (AI credits, camera, software, dates) | Color profile and rotation, so the picture looks the same |
| PDF | Author, creator, producer, title, subject, keywords, dates, XMP | Pages and content |
| Word, Excel, PowerPoint: docx, xlsx, pptx, plus templates and macro-enabled files | Author, last saved by, company, manager, program, editing time, dates, custom properties, Word revision IDs, the attached template's folder path, the folder an Excel file was saved in. Comment and tracked-change authors become "Author", the way Office's own "remove personal information" does | Comments and tracked changes themselves |
| Video: mov, mp4, m4v | Titles, GPS, device make and model. Recording dates are zeroed | Video and audio |

Also:

- Unlocks locked files (Gamma exports are often locked).
- Removes the "Where from" download address Finder shows in Get Info.
- Works on single files or whole folders. Folders are searched all the way down, leaving out hidden files and app or photo library packages.
- Reads each file back afterward and tells you if anything identifying is still there.
- Shows a notification with the result: what was stripped, what was skipped and why.

Left alone on purpose:

- Signed PDFs and signed Office files. Stripping would break the signature.
- Files that need a password to open.
- Old Office formats (.doc, .xls, .ppt). Save them as .docx, .xlsx or .pptx first.
- Any other file type. It's named in the notification, so nothing is skipped without a word.

Files are changed in place. No backup copies are made.

## Requirements

- macOS (tested on macOS 27.2)
- Homebrew
- exiftool and qpdf (the installer adds them)
- python3 for Office files. It comes with the Xcode command line tools, which Homebrew installs.

## Installation

### Quick install

```bash
# Install Homebrew if you don't have it
/bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"

git clone https://github.com/BeBraveBeKind/Strip-Image-Metadata.git
cd Strip-Image-Metadata
./install.sh
```

The installer adds exiftool and qpdf if they're missing and creates the Quick Action **Strip Metadata**. To use another menu name, run `./install.sh "My Name"`. Run it again after a `git pull` to update.

### Manual install with Automator

1. Run `brew install exiftool qpdf`
2. Open **Automator** and choose **Quick Action**
3. Set "Workflow receives current" to **files or folders** in **Finder**
4. Add a **Run Shell Script** action
5. Set "Shell" to **/bin/zsh** and "Pass input" to **as arguments**
6. Paste the entire contents of `strip-metadata.sh` into the script box
7. Save the workflow (⌘S) as **Strip Metadata**

![Automator Setup](automator-setup.png)

## Usage

1. Right-click any file, several files or a folder in Finder
2. Choose **Quick Actions** → **Strip Metadata**
3. A notification shows what was stripped and anything that was skipped

From Terminal:

```bash
./strip-metadata.sh photo.jpg deck.pdf "Board Report.docx" exports/
```

The result prints instead of showing a notification.

## How it works

- **Images and videos:** `exiftool -all=` removes every tag it can write. For images, the color profile and the rotation flag are copied back.
- **PDFs:** `exiftool` alone only hides PDF metadata. It appends the change to the file, and the old author and producer can be restored. So after exiftool clears the fields, `qpdf` writes the whole file out fresh, which leaves the old values out.
- **Office files** are zip packages of XML parts. exiftool can read their properties but not change them, so the script edits the parts directly. It empties the property parts, renames comment and change authors, and drops revision IDs and saved folder paths. Every other part is copied unchanged, and the zip entries get a fixed 1980 date so they carry no time stamps.
- **Check:** each file is read back for identifying tags. Anything left is listed in the log.

Every run is logged to `~/Library/Logs/strip-metadata.log`.

## Limits

- An Excel link to another workbook keeps its file path, or the link would stop working. The check reports it.
- In Office files, comment text is kept. That includes the name Excel adds at the start of an old-style comment.
- Macros in macro-enabled Office files (.docm, .xlsm, .pptm) are left as they are, and they can hold a name or folder path.
- In PDFs, tags inside individual embedded images aren't removed.
- iPhone videos can carry location in a separate timed track that isn't removed.

## Troubleshooting

**Nothing seems to happen**
- Look for the notification in Notification Center. Notifications come from Script Editor, so allow them in System Settings → Notifications → Script Editor.
- Check `~/Library/Logs/strip-metadata.log`. Every file is listed with OK, SKIP, CHECK or FAIL.

**"exiftool is missing" or "qpdf is missing"**
- Run `brew install exiftool qpdf`. The script looks in `/opt/homebrew/bin` (Apple Silicon) and `/usr/local/bin` (Intel).

**Quick Action doesn't appear in the right-click menu**
- Check System Settings → General → Login Items & Extensions → Finder to make sure it's turned on.
- Try logging out and back in.

## License

MIT License - see LICENSE file for details

## Contributing

Issues and pull requests welcome.

## Author

Created by Michael Browne, Rise Above Partners, for cleaning up AI-generated images from Gamma, Nano Banana and similar tools, and now PDFs and Office files too.
