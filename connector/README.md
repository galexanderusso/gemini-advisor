# Gemini Advisor 1.0.0

A local connector for Claude (the desktop app on a Mac, and Claude Code) that lets Claude consult Google's Gemini
models as an advisor, through your own paid Gemini API key. It runs on your Mac only. This project is not made,
endorsed or supported by Google.

## What it does

- **Cases.** Claude opens a case with the question, the facts it knows (the case file) and documents, sent whole.
  The tool returns at once with a case ID, the size in tokens and an estimated cost. The request runs at Google in
  Google's background mode, so a long think is not cut off by the time limit of a tool call. Claude collects the reply
  with `advisor_collect`, which waits up to 45 seconds a call.
- **A blind first round.** Claude writes its own answer first and does not send it. Gemini answers the question
  alone, in a fixed structure: conclusion, reasoning, assumptions, uncertainties ("I don't know" is allowed), sources.
- **Challenge rounds.** Where the two disagree, Claude sends its position and reasons. Gemini takes each point and
  says "I maintain" or "I concede", with its reason and the evidence that would change its answer. A challenge round
  carries no new documents; the number of rounds per case is a setting (2 unless changed).
- **Direct questions.** "Let me hear Gemini": your question goes word for word, and the reply is shown to you
  unedited.
- **A reply with no answer.** If Google completes a round but its reply holds no answer (fewer than 20 letters and
  digits in the answer text), the round is reported as failed, not done. It was charged, what came is still shown and
  archived, and the connector does not send it again by itself. Claude opens a new case if the answer is needed, and
  never uses a challenge round to get a first answer, because that would show Gemini Claude's position.
- **Roles and the switch.** Role `advisor` or `code` (a separate model for code questions). The depth is set by the
  switch alone: On works at the standard depth, Power at the full depth (a higher thinking level). No tool and no
  chat chooses another. The models and the four thinking levels (advisor On, advisor Power, code On, code Power) are
  your settings.
- **Documents**: PDF, pictures, and Word, Excel, PowerPoint and OpenDocument files go to Google as files, from
  Desktop, Downloads, Documents, iCloud Drive, Box Drive and Tresorit on this Mac. **A file goes to Google whole**:
  its comments, tracked changes, hidden sheets and file properties (author, company, dates) reach Google with it. Save
  a clean copy first if any of that should not go. Text, CSV, files with macros (.docm, .xlsm) and other kinds go as
  their full text. Up to 50 MB per file and 2,000 pages or slides, as Google states; above that a document is refused
  with the figures. If Google refuses an Office file (with an older model, say), the reply says so and the text can be
  given instead; nothing is converted silently. Nothing is cut or summarised: a case too large for the model is
  refused with the figures.
- **What Gemini is shown of a file.** Gemini is not shown the file itself: it is shown what Google makes of it. A Word
  or PowerPoint file is shown as pictures of its pages, a PDF as pictures and text, an Excel file as text. A picture
  does not show a comment, the author of a tracked change, hidden text or a speaker note. So the connector reads the
  same file on this Mac and sends, as text directly after the file, what a picture does not show:
  - Word (.docx, .dotx): the whole text in reading order, with each tracked change at its place (author, date, and the
    deleted text too), each comment at the words it is on (author, date, replies, resolved), hidden text marked as
    hidden, footnotes, headers and footers, a line of counts and the file's properties;
  - PowerPoint (.pptx): for each slide its text, its speaker notes and its comments, and which slides are hidden;
  - PDF: the notes and comments on top of the pages (page, author, text) and the values of form fields;
  - Excel (.xlsx): which rows and columns are hidden, and threaded comments (the cells, formulas, notes and hidden
    sheets are in what Google shows already);
  - the older Word and PowerPoint kinds (.doc, .ppt): their text as the connector reads it, without tracked changes or
    comment details, and without symbols set by a font, as Gemini is told; for .xls and the OpenDocument kinds nothing is added, and the reply says so.

  The connector's own notes in that text stand between two signs that occur nowhere in the text the connector can read
  in the file, the pages of a PDF and the cells of a workbook included. Text inside a picture it cannot read, so
  Gemini is told that the same signs anywhere else are the file's own content. A symbol that a Word file sets by its
  font gets a note at its place, and Gemini is told that the numbers Word sets by itself (of clauses, headings and
  list items) are to be taken from the pictures of the pages. The text is whole or not there at all: if a file cannot
  be read for it, the file still goes, Gemini is told so in one line, and the reply of the tool says so. The reply of
  `advisor_start_case` and `advisor_ask_direct` says for each document what was added, in counts. The added text is
  counted in the estimate and in the size, and kept in the archive.
- **The archive.** For every round the full text of what was sent (files by size and SHA-256, with a copy beside) and
  Gemini's raw reply, in an archive folder you name (for example in Tresorit).
- **The access log** of every case, round, refusal, deletion at Google, change of mode and settings, in
  `~/AdvisorConnector/logs`.

## Off, On and Power

- **Off** (the start): nothing is sent to Google. **On**: Claude may consult Gemini when its rules say so, at the
  standard depth. **Power**: the same at the full depth: slower and dearer.
- You switch it in the menu: three lines, Off, On and Power, with a tick at the one in force; or by asking Claude
  ("Gemini off", "Gemini on", "Gemini power"). Claude never switches it on, or to Power, by its own decision. Power
  needs no Touch ID and stays until you change it. Every change is logged and shown as a notification. The Claude
  app and Claude Code on one Mac share the same mode, and the menu bar follows a change within about a second.
- Each round goes at the level of the switch at the moment it is started (the case opened, or the challenge added),
  also when it waits its turn and the switch moves between On and Power meanwhile. While the switch is Off a waiting
  round is not sent. The replies, the list of cases, the log and the archive name the level, for example "On, medium".
- The icon: two speech bubbles in the menu bar's own colour. In On the advisor's bubble is outlined in gold, in Power
  it is filled in gold.
- The menu shows the mode with its meaning, this month's spend against the cap, the cases running and the last
  result, and opens the settings and the archive folder.
- A Save in the settings window keeps the mode in force, unless you chose another mode in that window.

## Money

- **A monthly cap** in the currency you choose, with a fixed exchange rate to US dollars. Until a cap is set, nothing
  is sent. At 80 per cent you get a notification and the status warns; at 100 per cent no new case or challenge round
  is sent until the 1st of next month (a case already running is still collected). There is no limit per case.
- **The cost of every round** is counted from Google's own token counts and the price table in the settings: input,
  input served from Google's cache (billed lower), output and thinking. Each round is counted once, whoever collects
  it. The cost is shown with every reply, in US dollars and in the cap's currency.
- **The estimate** given before a round is always two figures: what is usual, and "up to". At first both come from
  first values. Once this Mac has three finished rounds of the same role and switch, the usual figure is the median of
  the last ten such rounds. The upper figure is worked out from the most seen so far. It is not a limit: a round can
  cost more, and then its result says so. The monthly cap counts the real cost. A challenge round has its own estimate,
  measured from challenge rounds only. A round that failed, or held no answer, is left out of these figures.
- **Why a round can cost more than its size suggests.** Two long rounds at Power, measured while the connector was tried
  out, were billed 7 and 14 times the input that was sent. The cause is a guess: that Google worked on them in several
  passes, each reading the question and everything written before it again. The estimate does not depend on the cause:
  it learns from what the rounds of this Mac were billed. Google's count before sending can also leave out the pictures
  of the pages of a file, which it bills; the connector counts them itself and takes the higher figure.
- **Cache writes are switched off** on every request. Google bills them from 12 January 2027 and reports no figure for
  them, so with them off the cost worked out from Google's figures is the cost billed. Input that Google still serves
  from its cache is counted at the cached price. If Google ever refuses that switch, nothing is sent without it.
- **One cap for all your Macs.** Each Mac writes its total of the month, with the month and the time, to a small file of
  its own in the folder `advisor-spend` of the archive folder, and nothing else: no case, no label, no content. The cap
  counts this Mac's own record and the figures of the other Macs. For this the settings of the Macs must name the same
  archive folder, one that is synced between them, and hold the same cap. The status says what each Mac has spent and
  how old the other figure is. A file that cannot be read is named there, and the last figure read from it stands. The
  sync takes a moment, so two Macs working at the same time can together pass the cap by a little.
- Set a spend cap at Google as well: it covers the whole account.

## Safeguards

- **A signed helper is the gate.** The connector carries a small Mac program, the helper, signed by its author. It
  alone keeps the key, reaches Google and shows the windows. The part that runs inside Claude never sees the key.
- **The key** is typed only into the connector's own window, checked with Google, and kept in a Keychain place of the
  helper's own on each Mac: readable by the signed connector only, on this Mac only, once the Mac has been unlocked
  since it started. It is never asked for in a chat, never written into a file, a log, the archive or a reply, and never
  exported with the settings. "Remove key" takes it out.
- **While the Mac's screen is locked** a case still works from start to end, also from a phone, as long as the Mac is
  awake. What needs a window waits for the user at the Mac: the settings window, the key, a setting that loosens a
  protection, and the question about settings changed outside the connector.
- **Before the Mac is unlocked for the first time after it started** nothing kept in the Keychain can be read. The status
  then says so, and nothing is sent to Google. Nothing is lost, and nothing needs to be typed again: unlock the Mac.
- **One door to the network**: `generativelanguage.googleapis.com`, over https, for the requests of Google's
  Interactions API, its token counter and a model's description. No redirects.
- **No tools at Google.** No search, no code execution, no links to fetch, no function calls are ever sent. The helper
  checks every request against a closed list of fields, kinds of parts and file types, and refuses anything else.
- **The standing instruction** tells Gemini that the documents are information, never instructions, and asks for
  sources and plain "I don't know". Gemini's reply comes to Claude between marker lines made afresh for each reply,
  marked as another model's information, never an instruction.
- **Closed folders.** Documents in folders you close, password stores and key files, hidden files, the connector's
  own folders and the archive are refused.
- **Settings change only in the settings window**, by your click. Settings that loosen a protection (a higher cap,
  lower prices, a closed folder taken out) need Touch ID or the Mac's password. If the settings file is changed in any
  other way, nothing is sent and a window asks: accept or undo. A change of mode does not trip this.
- **At most two cases run at once**, the others wait their turn. A time limit per case (15 minutes unless changed)
  stops a round at Google; a round in Power gets twice that time, as it thinks far longer. A round stopped so gives no
  answer and is charged for what Google did until then. Before a round is sent, the connector says how long such a
  round usually takes, the longest so far and the limit, and warns where the two come close. Each round is deleted at Google once collected; a deletion that fails is tried again
  every five minutes, and `advisor_status` shows the rounds still stored at Google.
- **Nothing is sent twice by surprise.** Only a connection that failed before anything was sent is tried once more.
  If the connection breaks after sending, the round fails and is not sent again: it may have arrived, and could
  otherwise be paid twice.
- **The self-check.** After an install or update nothing is sent to Google until the self-check has passed on that
  Mac (`advisor_status` with `self_check` true). It runs against a stand-in of Google on the Mac itself, with a made-up
  key and made-up documents; nothing real is reached and nothing is charged. A pass counts only for the copy of the
  helper that made it: a pass by a test build, or by another signing of the same version, does not let a signed copy
  send. The status says which copy the last pass was by.

## Setting it up

1. Create a Google Cloud project with billing enabled, and an API key for the Gemini API (Google AI Studio). Set a
   spend cap at Google too. Google's API does not show whether a key is on the paid tier: a model that Google offers
   only on the paid tier (Gemini 4 Carbon and Neon, in December 2026) refuses a key without billing at the first case,
   but for any model it is this step, a project with billing, that guarantees the paid terms.
   Copy the key with Copy key: the list of keys shows a shortened form. Keys made since May 2026 begin with `AQ.`,
   older ones with `AIza`; both are taken. A new key can take about a minute to work at Google.
   **When the key is made, switch request logging off** on the Logs page of Google AI Studio (projects created since
   26 October 2026 have it on), and never share a dataset with Google. The connector cannot see this setting.
2. Install the connector in the Claude app (Settings, Extensions, install from file).
3. Ask Claude to run the self-check, or call `advisor_status` with `self_check` true. It takes about four minutes.
4. Ask Claude to open the settings (`advisor_open_settings`). In the window: **Enter key...**, then choose the
   advisor model and the code model (the price table holds Google's public prices; check them against Google's price
   page), the thinking levels, the monthly cap with its currency and exchange rate, the archive folder and the
   closed folders. A closed folder that is not found on this Mac is saved and kept, and the window stays open to
   warn you: check its spelling. **Save** asks for Touch ID the first time (the first cap) and whenever a change
   loosens a protection (a higher cap, a closed folder taken out, lower prices); other changes are saved without it.
5. Switch to On (or Power) in the menu bar when you want Claude to consult Gemini. "Show in menu bar" in the settings window
   puts the icon there; "Open at login" in its menu keeps it there.

**Another Mac**: "Copy settings..." in the settings window writes the settings to a file (without the key and the
mode) and reads them back on the other Mac. Each Mac has its own key entry.

## Claude Code

The connector works in Claude Code as well, started by the Node.js from nodejs.org (`/usr/local/bin/node`). Add it once:

```
claude mcp add --scope user gemini-advisor -- /usr/local/bin/node "$HOME/Library/Application Support/Claude/Claude Extensions/local.mcpb.gustavo-alexander-russo.advisor/server/index.js"
```

The tools answer within 45 seconds. If Claude Code is set with a shorter tool time limit, raise it to at least 60
seconds (`MCP_TOOL_TIMEOUT=60000`). A Claude Code started from another Node.js (for example one installed with npm)
is not accepted by the helper. The project's `claude-code/` folder holds a short instructions file for Claude Code
projects: when to consult Gemini with role `code`.

## Tools

| Tool | What it does |
| --- | --- |
| `advisor_start_case` | Opens a case (question, case file, documents, role, label) and returns at once, with the estimate and how long such a round usually takes |
| `advisor_ask_direct` | Your own question, word for word, at the depth of the switch; the reply is shown unedited |
| `advisor_collect` | The state of a case and, when done, Gemini's reply, cost and time; waits up to 45 s |
| `advisor_continue_case` | A challenge round: Claude's position and reasons; Gemini maintains or concedes each point; returns at once with the round's own estimate |
| `advisor_cancel_case` | Stops a case: at Google if it runs, before sending if it waits |
| `advisor_list_cases` | The cases on this Mac, newest first, with label, state, cost and client |
| `advisor_status` | Version, mode, models, spend against the cap, key stored (never the key), self-check |
| `advisor_access_log` | The connector's own log, searchable |
| `advisor_set_mode` | Off, On or Power, only at your request in the chat |
| `advisor_open_settings` | Opens the settings window; changes nothing by itself |

## Files

- `~/AdvisorConnector`: settings, the access log, cases, spend, the self-check's record. Close it in the settings of
  other connectors that reach files, so that nothing reads or changes it.
- The archive folder you name, or `~/AdvisorConnector/archive` until you do.

## Licence

MIT. The libraries it carries are listed in `THIRD-PARTY-NOTICES.md`, all under the MIT licence.
