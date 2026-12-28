<img src="connector/icon.png" width="96" alt="Gemini Advisor icon">

# Gemini Advisor: a second opinion from Google's Gemini models, for Claude on a Mac

A local connector for the Claude desktop app and Claude Code. It lets Claude put a question, with documents, to Google's
Gemini models through **your own paid Gemini API key**, and compare the answer with its own. It starts switched off, has a
monthly cap on what it may spend, and keeps an archive of everything that was sent.

This is an unofficial project. **It is not made, endorsed or supported by Google.** "Gemini" and "Google" are trademarks of
Google LLC, named here only to say which service the connector works with. "macOS" is a trademark of Apple Inc.

## What leaves your Mac

When you or Claude ask Gemini something, **the question, the facts Claude adds and the whole documents go to Google**, with
their comments, tracked changes, hidden sheets and file properties. Save a clean copy first if any of that should not go.

- They go to one address only, `generativelanguage.googleapis.com`, encrypted. Nothing goes to the author of this project.
- The request runs in Google's background mode, so Google holds the case until the connector has collected the reply. The
  connector then deletes it there, and tries again if that fails. This deletes the stored case only. By its terms Google
  also logs what is sent and answered for a limited time, on the paid services too, to detect misuse and for legal duties;
  its [usage policies](https://ai.google.dev/gemini-api/docs/usage-policies) gave 55 days in December 2026. The connector
  cannot delete that.
- Before the first round the whole case goes to Google's free token counter, at the same address. So a case that is refused
  because Google counted it as too large has already reached Google. A challenge round sends the whole case again.
- Google also keeps a log of the requests in your own project. The switch on the Logs page of Google AI Studio does not stop
  this for the connector's rounds: each round asks Google to store it, because background mode needs that, and by Google's
  description such a request overrides the switch. Google's pages do not say whether the connector's deletion clears this
  log too. So set its retention to the shortest time, 7 days (step 1 below). The connector cannot see these settings.
- While the connector is switched off, no question and no document is sent. A case already sent can still be collected,
  stopped or deleted.

What Google may do with what it receives is in Google's terms: read them before you send anything confidential.

## Google's terms

You use Google's service under your own agreement with Google. At the time of this release the
[Gemini API terms](https://ai.google.dev/gemini-api/terms) said, among other things, that the API is for professional or
business purposes and not for consumer use, that users must be 18 or older, that it is offered in certain regions only, and
that in the European Economic Area, Switzerland and the United Kingdom only the paid services may be used for clients
offered to users. They also said that the API may not be used in clinical practice or to give medical advice, and that its
answers are not to be relied on as medical, legal, financial or other professional advice. Terms change: Google's page is
what counts.

## What you need

- A Mac with macOS 14 or newer.
- The Claude desktop app. Claude Code works too, once the connector is installed in the app.
- A Google Cloud project with billing, and an API key for the Gemini API. **Google charges you for every round.**

## Install

1. In Google AI Studio, make an API key in a project with billing. Set a spend cap there too, and, in the settings of the
   Logs page, switch logging off for both kinds of request and set the retention to 7 days. The switch alone does not cover
   the connector's rounds (see "What leaves your Mac").
2. Download `advisor-1.0.0-signed.mcpb` from the Releases page of this project. The release gives the file's SHA-256
   fingerprint; on a Mac, `shasum -a 256` followed by the file shows it.
3. Double-click the file, or in the Claude desktop app go to Settings > Extensions > Advanced settings > Install Extension
   and choose the file. Then start a new chat.
4. Ask Claude to "run the self-check of Gemini Advisor". It tries itself against a stand-in of Google on your Mac, with
   made-up documents: nothing is sent and nothing is charged. It takes four to seven minutes.
5. Ask Claude to "open the settings of Gemini Advisor". Enter the key in that window, never in a chat. Choose the models, the
   monthly cap, the archive folder and the folders to keep closed. Until a cap is set, nothing is sent.
6. Switch it to On, in the menu bar or by asking Claude.

The whole description is in [connector/README.md](connector/README.md): cases, the switch, money, safeguards, settings, all
ten tools and Claude Code. A text for the instructions of a Claude Code project is in
[claude-code/](claude-code/gemini-advisor-for-claude-code.md).

## How it protects you

- **The key** is kept in the Mac's Keychain by a small signed program, the helper. The part that runs inside Claude never
  sees it, and it is never written to a file, a log or a reply.
- **Off, On and Power.** Claude is told never to switch it on by its own decision.
- **The monthly cap** stops new rounds at 100 per cent. A single round has no limit of its own: it can cost more than
  estimated, and a round that is running when the cap is reached is still charged.
- **Settings that loosen a protection** need Touch ID or the Mac's password.
- **Gemini's reply** comes to Claude marked as information from another model, never as an instruction. Both models can be
  wrong: check what matters.

## What is in this repository

| Folder | What it holds |
| --- | --- |
| `connector/` | The released installer, unpacked, without the compiled helper |
| `helper/` | The source of the helper, in Swift, and the script that builds it |
| `claude-code/` | A text for the instructions of a Claude Code project |
| `tools/` | Scripts that run the self-check and list the tools, in a scratch folder |

**To compare the helper with its source.** The helper in the installer carries the SHA-256 of the sources it was built from.
This prints the same figure from this repository:

    cd helper && cat *.swift Info.plist build.sh | shasum -a 256

For 1.0.0 it is `4198fa272b53f0b818856cefd3d71031240a1cf75c66bec97941a940ad39694f`, and in the installer it stands as
`AdvisorSource` in `AdvisorHelper.app/Contents/Info.plist`.

**To build and try it yourself**, with Apple's Command Line Tools and Node.js:

    sh helper/build.sh
    node tools/selfcheck-run.mjs

A helper built this way is not signed by the author. It works in the self-check only: it takes no key and sends nothing to
Google. In such a build the smallest sizes of the menu icon are drawn a little differently.

## What was tested, and what was not

Tested, for version 1.0.0:

- The self-check, 243 checks, inside the Claude app on two Macs with Apple silicon, with the signed installer: passed.
- Real rounds at Google with made-up documents, in On and in Power, also while the Mac's screen was locked. They were
  made with the last test version, which differs from 1.0.0 by its version number only.
- The helper built from this repository: with the seals taken off, it is the same program byte for byte as the one in the
  installer, for both kinds of Mac.

Not tested:

- Macs with Intel processors. The helper is built for them, but has not been tried on one.
- A real round with an OpenDocument file (.odt, .ods, .odp).
- A real round with a file that Word or PowerPoint itself saved with comments; the self-check uses made-up files.
- The status after a restart of the Mac, before it is first unlocked.

A known slip in the text: the description inside the installer says that all libraries are under the MIT licence. A few are
under other permissive licences (ISC, BSD, and Apache 2.0 for the PDF reader); `THIRD-PARTY-NOTICES.md` has the right list.

## Support

Provided as it is, without warranty. For questions or problems, open an issue in this project; they are answered as time
allows. For a security problem, see [SECURITY.md](SECURITY.md).

## Licence

MIT, see [LICENSE](LICENSE). The libraries are listed in [THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md).
