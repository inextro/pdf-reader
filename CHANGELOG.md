# Changelog

## 1.4.0

- New: Recently Deleted. Deleted papers no longer disappear at once. They move, with their PDFs, to
  **Recently Deleted** in the sidebar and stay there for 30 days. Select it to see them in the list, then
  **Put Back** a paper to its collections and PDF location, or **Empty Trash…** / **Delete Immediately…** (`⌘⌫`)
  to remove them for good. Deleting a collection moves its papers there too, and `⌘Z` still undoes a delete.
  The PDFs are kept in the hidden `.Quillo/Trash` folder of your workspace, and the backup includes the trash.
- New: When you delete a collection's folder in Finder, its papers whose PDFs can't be found elsewhere move to
  Recently Deleted and Quillo tells you. If several folders disappear at once (for example while Google Drive is
  syncing), Quillo changes nothing and asks first.
- Changed: **Unlinked PDFs** is now **Not in Library**, and selecting it shows the PDFs in the list instead of a
  separate window. Select files and click **Add to Library**, or right-click to open one or show it in Finder.
- Changed: The Chrome extension reloads itself after Quillo updates it, so you no longer need to click **Reload**
  in Chrome. This update asks you to click it once more.

## 1.3.1

- Fixed: The citation preview no longer spills over the sidebar or the Claude panel when the link is near the edge of
  the page, and the first line of the reference is no longer cut off.
- Fixed: Double-clicking a paper sometimes did nothing when its PDF had been opened before the Quillo window was
  ready. It now opens in a tab.
- Changed: The project moved to github.com/inextro/quillo. Updates keep working from older versions.

## 1.3.0

- New: Ask Claude about the text you select. Select text in a PDF and ask in the Claude panel; the selection is sent
  with your question and shown above it. With highlight mode on, hold `C` while dragging to select without
  highlighting. While text is selected, the corner of the question box shows it instead of the page number; click it
  to deselect. The selection is cleared after you ask.

## 1.2.0

- New: Claude knows which page you are looking at. Ask about "this figure" or "this table" and Claude looks at the
  page on screen. If that page is in the references or appendix, it is sent with your question, so there is no
  extra wait. The page shows as **p.5** under the question box; click it to stop sending it.
- Fixed: Pasting an image with `⌘V` into the Claude question box did nothing. Screenshots, images copied from
  Preview or a browser, and image files copied in Finder now paste, and image files can be dropped onto the box.
  Text copied from a document still pastes as text.

## 1.1.1

- Fixed: Renaming a PDF in Finder no longer leaves its paper without a PDF. Quillo links the paper to the renamed
  file: when one PDF disappears and one new PDF appears in the same folder, or when the new PDF's first pages
  contain the paper's title. A new PDF that is a different paper is not linked.
- Fixed: A Claude conversation stays with its paper when the paper is moved to another collection, its file is
  renamed, or the workspace folder is moved. Claude also gets the paper's title, authors, venue, and year from the
  library.

## 1.1.0

- New: **Ask Claude about the paper you are reading.** Press `⌘K` (or the Claude button in the toolbar) to open a
  chat panel on the right of a PDF tab. It uses Claude Code on this Mac with your Claude plan, so no API key is
  needed. The first time, click **Connect**; Quillo checks that Claude Code is installed and signed in and shows the
  account it will use.
  - Claude reads the paper's main pages as a PDF, so tables, figures, and equations are understood. References and
    appendices are sent only when an answer needs them.
  - Answers show formulas, tables, and lists. Click a page reference such as (p.4) to jump there.
  - Paste or drop images into the question box.
  - Choose the model and effort under the question box. **Instructions for Claude**, above the question box, tells
    Claude about you and how to answer; it applies to every paper and is not used anywhere else.
  - Each paper has its own conversation. Conversations not used for 30 days are deleted.
- Changed: The library and the PDF tabs share one sidebar width, so switching tabs no longer shifts the content.

## 1.0.11

- New: Edit a citation key right in the library list. Select a paper, then click its Citation Key cell again to edit
  it. Press Return to save or Esc to cancel. Double-clicking still opens the PDF. A key that another paper already
  uses (ignoring case), or one with spaces or characters that break BibTeX, is not saved, and Quillo tells you why.
- New: In the Chrome extension, a paper that is already in your library can be added to the selected collection as a
  reference with **Add as reference** (the default button). **Move here** (formerly Save Again) still updates the
  paper and moves it, and shows what moves, such as `archive → RL-temp`. If the paper is already in that collection,
  both buttons are off; if Allow references is off in Settings, Add as reference is off. After updating Quillo,
  click Reload (↻) on Save to Quillo in `chrome://extensions`.
- Changed: **Add by Identifier** (`⇧⌘N`) with a paper that is already in the library now adds it to the selected
  collection as a reference, instead of only saying it is already there. With Allow references off, it tells you
  where the paper is.
- Changed: Quillo opens to the collection, tag, or list you were viewing last, instead of All Items, so the Chrome
  extension also saves into that collection again, like Zotero.

## 1.0.10

- New: **File → Restore Library from Backup…** rebuilds the library from a backup in your workspace folder: papers,
  authors, PDFs, collections, tags, and notes. Choose the latest backup or a daily copy. A copy of the library it
  replaces is kept in `~/Library/Application Support/PaperLibrary`. If Quillo starts with an empty library (a new
  Mac, or the database was lost) and the workspace has a backup, it offers to restore it.
- New: Daily copies of the backup. Quillo keeps the last state of each day you change the library, for the last 30
  such days, so a mistake can be undone even after the latest backup has been overwritten.
- Changed: Backups now live in a hidden `.Quillo` folder in your workspace (`.Quillo/Quillo.json` and
  `.Quillo/Quillo-<date>.json`), so the workspace shows only your collections. `Quillo.json` is moved there the first
  time. Google Drive still syncs the folder.
- Changed: An empty library no longer overwrites a backup that has papers, and the backup is also written when Quillo
  starts. It now keeps unused tags, years, and Zotero keys, so importing from Zotero after a restore doesn't add
  papers twice.

## 1.0.9

- New: **Journal Abbreviation** in the info panel for journal articles, filled in from CrossRef when you save a paper
  (when CrossRef has one). Copy BibTeX still writes the full journal name; **Copy BibTeX with Journal Abbreviations**
  (`⌥⇧⌘B`, or hold `⌥` in the menu) writes the abbreviation for that copy only.
- New: Copy BibTeX writes `numpages` for papers with an article number (ACM and others), counted from pages such as
  `1–25`, so ACM's style prints "Article 50, 25 pages".
- Changed: The info panel shows what goes into a reference. For a conference paper: proceedings title, conference
  name, series, date, volume and pages, publisher, place, DOI, URL; for a journal article: journal, abbreviation, date,
  volume, issue, pages, DOI, URL. Fields that don't appear in a reference (Extra, abstract, ISSN, ISBN, language,
  library catalog, accessed, event place, …) are kept but no longer shown. The abstract can be turned back on in
  Settings. Field names are in title case.
- Changed: Copy BibTeX leaves out `issn` and `isbn` by default. Turn them back on in **Settings → BibTeX**.

## 1.0.8

- New: **Duplicates** in the sidebar shows papers that seem to be in your library twice: the same DOI, the same arXiv
  number, or the same title. Selecting one shows where the other copy is, and **Show Both** selects them together.
  The item appears only when there are duplicates.
- Changed: The info panel follows Zotero's order by default: the citation key right under the title, then authors,
  venue, volume, issue, pages, date, and identifiers, with the abstract, PDF, and notes after them and collections and
  tags at the bottom. You can still reorder the fields in Settings.

## 1.0.7

- New: **Settings → BibTeX** chooses the fields Copy BibTeX writes, with a live preview. Copy BibTeX can now also write
  `month`, `isbn`, `issn`, `abstract`, and `keywords` (your tags, without status tags), and the URL even when a paper has
  a DOI. When you leave out `eprint`, an arXiv paper keeps its arXiv number in `howpublished`.
- New: Papers you save from Chrome are looked up in DBLP, which covers computer science conferences such as NeurIPS,
  ICML, and ICLR that have no DOI. Empty fields are filled in. If DBLP has a different year, pages, volume, issue, DOI,
  or type, the info panel shows it and you choose **Use This** or **Keep Mine**.
- New: **File → Check Library with DBLP…** does the same for the papers already in your library. It never overwrites
  what you have; for arXiv papers that have since been published, it offers **Use Published Version**.
- New: **Needs Review** in the sidebar gathers the papers with something to choose. It disappears when you are done.
- New: Dates are more precise. For a paper with a DOI, the date the publisher registered (CrossRef) is used; for a
  conference without one, the month the conference was held. A date that has only the year is offered its month.
- Changed: Papers tagged **Verified** are never filled in silently. Differences are still shown, with a note that
  you verified the paper.
- New: While checking, a progress bar at the bottom of the library shows how far it has got.
- New: The info panel shows the first five authors of a long author list, with **Show N More**.
- New: **Settings → Adding Papers** can check every week whether arXiv papers in your library have been published. Off
  by default.
- New: Papers saved from OpenReview are marked as conference papers only when accepted, with the conference name.
- Note: DBLP and OpenReview block requests from apps, so Quillo looks them up through the Save to Quillo extension.
  Keep Chrome open; the extension asks you to click **Reload** once.

## 1.0.6

- Changed: A new app icon: a book with a quill, to match the name Quillo. The Chrome extension uses it too.
- New: **Copy BibTeX** (`⇧⌘B`, or right-click a paper) copies BibTeX entries for LaTeX, keyed by each paper's
  citation key. Paste them into your `.bib` file.
- Changed: New citation keys no longer differ from an existing key only in letter case (`SoG` and `SOG`), because
  BibTeX treats those as the same key.
- Fixed: When Quillo is your default PDF app, PDFs outside your workspace (for example in Downloads) now open in
  Preview again. They were opening as Quillo tabs.

## 1.0.5

- PaperMark is now built into Quillo. If you used PaperMark, delete PaperMark.app and use Quillo.
- Changed: PaperLibrary is now called **Quillo**. Your library, settings, and workspace stay as they are. When
  PaperLibrary updates itself to this version, it renames its app file to `Quillo.app` on first launch. The backup
  in your workspace folder is now `Quillo.json` (the old `PaperLibrary.json` is renamed).
- New: Quillo has one window with a tab bar. The library stays at the front of the tab bar, and papers open as
  tabs after it. `⌘L` goes back to the library (`⌘L` was `⌘0`, which is now Zoom to Fit), `⌘W` closes a paper
  tab, and `⇧⌘[` / `⇧⌘]` move between tabs. The sidebar shortcut is `⌘B` in both the library and the papers, and
  each remembers its own sidebar.
- New: Quillo can be your default PDF app. PDFs inside your workspace open in Quillo, and every other PDF opens in
  Preview. Quillo asks once; change it with **Quillo → Default PDF App…**.
- New: Your PaperMark colors, shortcuts, and open files come over the first time Quillo runs. Reader shortcuts are
  in **Settings → Reader**.
- Removed: The reader's Files tab (folder tree). The library takes its place.
- Changed: The Chrome extension is now **Save to Quillo**. Quillo asks you to click **Reload** on it in Chrome.

## 1.0.4

- New: Journal articles numbered by article instead of by page (ACM Transactions, Elsevier, Springer) get an
  **Article No.** field. Citations now read "Article 12, 25 pages" (ACM), ", Article 103403" (APA) or "Art. no. 103403"
  (IEEE) instead of "pp. 103403". PaperLibrary reads the number from Crossref or from the PDF's first page when you
  save a paper, and fills it once for papers already in your library.
- Improved: The info panel shows only the fields that belong to each type. Conference papers no longer show empty
  Volume and Issue rows; journal articles show Pages or Article No.; publisher appears only where it matters. Fields
  that already have a value always show.
- Improved: Conference papers that Zotero saved as journal articles (NeurIPS, ICLR and similar) become conference
  papers.
- Changed: One DOI field per paper. A preprint uses its arXiv DOI (10.48550/arXiv.…); a published paper uses its
  publisher DOI. The separate arXiv field is gone from the info panel, columns and search, and searching by DOI also
  finds arXiv IDs.
- PaperMark has no visible changes in this version.

## 1.0.3

- New: PaperLibrary updates itself, like PaperMark. Once a day it checks for a new release and shows what's new.
  Click **Install and Relaunch** to update in place, or choose **PaperLibrary → Check for Updates…** any time. Turn
  off the daily check in Settings (`⌘,`). When an update changes the Chrome extension, PaperLibrary asks you to click
  **Reload** on it in Chrome.
- Note: PaperLibrary 1.0.2 and earlier can't update themselves, so install this version by hand once.
- PaperMark has no visible changes in this version.

## 1.0.2

- Fix: Copied citations no longer include ORCID links or "View Profile" as authors. Some papers imported from Zotero
  (saved from the ACM Digital Library) had these mixed into the author list. PaperLibrary removes them from your
  library when it opens, and filters them out of papers you save or import from now on. Author names that had an
  ORCID attached keep the name and drop the link.
- PaperMark has no changes in this version.

## 1.0.1

- Improved: When PaperLibrary opens for the first time, it asks you to choose your workspace folder or import your
  Zotero library before anything else. Before, you could start without one, and PDFs saved from Chrome and new
  collections had nowhere to go. Until a workspace is chosen, the Chrome extension asks you to open PaperLibrary
  and choose one.
- PaperMark has no changes in this version.

## 1.0.0

- New: **PaperLibrary**, a paper library app that comes with PaperMark and replaces Zotero for everyday use.
  Install both apps from this release. PaperLibrary keeps the bibliographic data, and PaperMark opens the PDFs.
  - Your workspace is a folder you choose, for example in Google Drive. Each collection is a folder inside it, and a
    paper's PDF lives in its collection's folder. A paper can also appear in other collections as a reference
    (`⌥`-drag or **Add Reference**). Changes you make in Finder show up in the library.
  - Save papers from Chrome with the **Save to PaperLibrary** extension. It adds the paper on the current page, with
    its PDF, to the collection selected in the sidebar, and fills in the details from CrossRef and arXiv. It works
    with sites such as ACM, IEEE Xplore, ScienceDirect, Taylor & Francis, Springer, arXiv, and OpenReview, using
    your school's subscription in the browser. Choose **PaperLibrary → Install Chrome Extension…** to install it.
  - Add a paper by DOI or arXiv ID (`⇧⌘N`), or import your Zotero library with its collections, tags, notes, and
    Better BibTeX citation keys.
  - Track your reading with status tags (To Do, In Process, Verified, Completed). Edit any field in the info panel,
    and copy citations in APA, ACM, or IEEE style (`⇧⌘C`).
  - Delete papers with `⌘⌫` and collections from the sidebar. Press `⌘Z` to bring them back, PDFs included.
- New: PaperMark can become your default PDF app. It asks once, and you can change it later with
  **PaperMark → Default PDF App…**. PDFs in your PaperLibrary workspace open in PaperMark, and other PDFs open in
  Preview. This replaces the separate PDFRouter app, which you can delete.
- Fix: When opening a PDF starts PaperMark, the tabs that were open when you quit come back next to it.

## 0.8.2

- New: Translations keep the equations. Math in the selected text is cut out of the PDF as an image and placed
  where it belongs in the translation, sized to match the text around it. In dark mode the equation follows the
  text color. **Copy** puts the original equation text instead of the image.
- Improved: The translation popover uses larger text and is wider, so longer passages are easier to read.

## 0.8.1

- Fix: You can drag from linked text, such as `Figure 3` or a citation number, to highlight or select it.
  Clicking without dragging still follows the link.
- Improved: Citation previews follow the current zoom, so the reference entry appears at the same size as the
  text on the page. A preview never gets wider than the PDF view.

## 0.8.0

- New: Translate treats the text as English by default, so a single word such as "infancy" translates right
  away instead of asking you to choose a language. Text that is clearly in another language, such as a Korean
  paragraph, is still detected. The translation appears in a popover with a **Copy** button (macOS 15 or later).
- New: The **New Tab** tab always stays at the right end of the tab bar. PDFs open to its left.
- New: Show/Hide Sidebar is now `⌘B` by default. A shortcut you changed in Settings stays as it is.
- New: Closing the last PDF tab keeps the window open with a New Tab. Close the New Tab to close the window.
- Fix: Highlights no longer break into pieces between words, such as in "Figure 3".
- Fix: Links covered by a highlight can be clicked again.

## 0.7.0

- New: After you click a link to a citation, figure, or table, a **Back to p. N** button appears at the bottom.
  Click it to return to where you were. Forward takes you to the link target again.
- New: The mouse back and forward buttons go back and forward, including MX Master buttons set up in
  Logi Options+.
- Improved: Citation previews show the whole reference entry, even when it continues in the next column or on
  the next page. Entries with very long author lists are shortened in the middle.
- Improved: Previews appear for more citations, such as split author–year citations and `Theorem [10]`.
  Links to sections, the appendix, and equations no longer show a wrong preview.
- Fix: Internal links no longer show a "Go to page N" tooltip.

## 0.6.0

- New: PaperMark checks for a new version once a day and shows what's new. Click **Install and Relaunch** to
  update in place, without downloading a zip or approving the app again in Privacy & Security. Choose **Later**
  or **Skip This Version** to wait. **PaperMark → Check for Updates…** checks right away, and Settings (`⌘,`)
  can turn off the daily check.
- Note: Versions before 0.6.0 can't update themselves, so install this version by hand once.

## 0.5.0

- New: Rest the pointer on a citation, such as `[23]` or `Park et al., 2023`, to preview the reference entry it
  points to. PaperMark finds the entry by its number or author name, so the preview is right even when the
  paper's link target is off. Links to figures, tables, and equations just jump.
- New: The sidebar's Pages tab is now a Contents tab with the PDF's table of contents and page numbers. Click a
  section to jump there; the section you are reading stays highlighted as you scroll.
- New: Back (`⌘[`) and Forward (`⌘]`) after following a link, a section, or a search result.
- New: The toolbar shows the current page and the page count.
- Changed: The default palette has four colors (pink, blue, yellow, purple). A palette you already customized is kept.
- Improved: Double-clicking highlights the whole word without surrounding quotes, so `‘t-SNE’` highlights `t-SNE`.
- Fix: Opening several PDFs at once (for example from Raycast or Finder) opened separate windows. They now open as
  tabs in the current window.
- Fix: Word snapping no longer extends into a superscript citation number, so dragging over `replay²¹⁻²³`
  highlights just `replay`. It also no longer pulls in a trailing apostrophe or closing quote.
- Fix: Numbers such as `84 × 84 × 4` were treated as phone numbers, which made them hard to highlight and could
  open a contact card on Force Click.

## 0.4.0

- New: The sidebar has a Files tab that shows the folders and PDFs around the current file, like an IDE
  explorer. Move up a level or pick any root folder, and double-click to open.
- New: PaperMark starts from your working folder (the file tree's root). Each launch opens a tab with its
  file tree next to the files you had open. On first launch it asks you to choose the folder.
- New: The tab bar's `+` opens a new tab that starts on the file tree. PDFs you open always become tabs in
  the current window, and the tab bar stays visible even with a single tab.
- New: Updated for the current macOS design, with glass toolbar buttons, the standard window controls, and
  the PaperMark icon next to the window title.
- Improved: The sidebar opens wider, and its edge is easier to grab and drag.
- Fix: While the eraser was on, toolbar clicks could be swallowed, so you could not turn the eraser off.
  Clicking the highlighter button while erasing now switches back to highlighting.

## 0.3.1

- Fix: Word snapping keeps brackets paired, so dragging `(word` highlights `(word)` instead of dropping the `)`.

## 0.3.0

- New: Translate sentences, not just words. Hold `T` while dragging over text, press `⌘T` on a selection,
  or right-click a highlight. Uses Apple's on-device Translation; hyphenated line breaks are joined first.
- New: Drags snap to whole words and stop at punctuation, so a typo like `results.In` highlights just `results`.

## 0.2.0

- New: Eraser. Hold `Space`, or toggle eraser mode with `⇧⌘E`, then click or rub over annotations to remove them.
- New: Settings window (`⌘,`) for changing keyboard shortcuts.
- New: `⌘1`–`⌘9` switch between palette colors.
- New: Click the selected color to edit it in the color panel. Right-click a color to remove it.
- New: Page thumbnail sidebar (`⌃⌘S`).
- New: Reopens the files you had open at the page you were reading.
- New: Remove or recolor underlines, strikethroughs, pen drawings, notes, and shapes made in other apps.
- New: App icon.
- Changed: Overlapping highlights merge into one layer instead of stacking.
- Changed: The default palette now matches PDF Expert's highlight colors.
- Changed: English UI, with the toolbar on its own row below the title bar.
- Changed: Universal build for Apple Silicon and Intel Macs.

## 0.1.0

- First release: drag to highlight in custom colors, search, zoom, undo, and automatic in-place saving
  that syncs through cloud folders.
