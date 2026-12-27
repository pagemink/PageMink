// A topic is also a bookmarkable page. Search matches the visible copy and examples.
import config from "./config.js";

const sync = config.supabaseUrl && config.supabaseKey;
const topics = [
  ["start", "Getting started", "Convert your first book",
    ["Use a file", "Open Converter and choose one or more books. You can also drop files onto the window or paste copied files with Ctrl+V or ⌘V."],
    ["Pick the output", "Choose an output from the list for EPUB or Kobo KEPUB. For a DRM-free Kindle book, choose EPUB or Markdown. Other inputs convert to EPUB."],
    ["Check and save", "Select Convert, then Preview to check the text. Download a copy before refreshing, or turn on Library before you convert."],
    ["Try it without a file", "Choose Try a sample on the converter. Add the story to the queue, then convert it to EPUB. Use the chapter picker to check both chapters.", "#/converter", "Open converter"]],
  ["formats", "Files and images", "Choose the right file",
    ["EPUB and Kobo KEPUB", "Both convert to Markdown, Word, Kindle AZW3, Kindle MOBI, HTMLZ or plain text. EPUB also converts to Kobo KEPUB."],
    ["Markdown files", "Text downloads as an .md file. Books with images or fonts download as a ZIP."],
    ["Extracting a ZIP", "Extract the entire archive into one folder. Keep the Markdown file beside its images folder. Moving only the text file can break relative image links."],
    ["Markdown to EPUB", "Use an .md or .markdown file. For safety the browser converter cannot collect images from other files on your computer. Use the command line to include local images.", "#/formats", "See all supported formats"]],
  ["manuscripts", "Writing an EPUB", "Turn a manuscript into an EPUB",
    ["Start a draft", "Select Paste text in Quick actions. Enter a book title, then type or paste your manuscript. You can try a sample while the text area is empty."],
    ["Create chapters", "Put a space after the # sign. Leave blank lines between paragraphs. Use ## for a section inside a chapter.", "code", "# Arrival\n\nThe boat reached the pier.\n\n## The letter\n\nAn envelope waited on the steps."],
    ["Add metadata", "Set the title, author and language for Markdown, plain text, Word, FictionBook, HTML, HTMLZ or Comic CBZ inputs. Use a language code such as en, hi or pt-BR."],
    ["Revise", "Use Edit text on a pasted draft. Saving changes clears its previous result and keeps the author and language. Download the previous version first if you need both."]],
  ["kindle", "Kindle books", "Convert DRM-free Kindle books",
    ["Supported inputs", "Choose a MOBI, AZW, AZW3 or PRC file. The extension identifies the container. A book protected by DRM cannot be converted."],
    ["EPUB or Markdown", "Choose EPUB for reading apps. Choose Markdown to edit the chapter text. To create Kindle files, start with EPUB or Kobo KEPUB."],
    ["Use one target for a batch", "Add two or more Kindle books. Use “Convert all to” above the list to choose a shared output. You can still change individual books."]],
  ["batches", "Folders and batches", "Process a collection",
    ["Select a folder", "Choose folder includes supported books in subfolders. Browsers without folder selection can still add multiple files. Unsupported files and duplicates appear as notes."],
    ["Limits", "Add up to 500 books at a time. For larger libraries, work in smaller batches."],
    ["Batch output", "“Convert all to” shows the outputs shared by books with a choice. It leaves completed books unchanged."],
    ["Convert and download", "Convert all starts ready books, with up to three conversions at once. The bar tracks completed books. With two or more results, Download all packages the completed files in an archive."],
    ["Undo a removal", "Select Undo after removing a book or clearing the list. You can also press Ctrl+Z or ⌘Z outside an input while Undo is available."]],
  ["reader", "Preview and downloads", "Check your results",
    ["Read text", "Choose Preview on a converted book. In an EPUB, move between chapters with the arrows or jump directly with the chapter picker. Copy chapter copies the current chapter."],
    ["Preview limits", "The reader shows text only. Markdown and plain text previews include the first 4 MiB. EPUB chapters larger than 4 MiB require downloading the book."],
    ["What was kept", "Choose What was kept on a converted book to compare it with the original. The list counts words, headings, links, pictures, footnotes and more, with examples of anything lost."],
    ["Check a book", "Choose Check book on an EPUB to find missing or damaged pictures, missing files, broken links and invalid pages."],
    ["Find a result", "Downloads lists completed results from this queue. Search by name or extension. The filter changes the list only. Download all still includes all completed books."],
    ["Keep a copy", "Downloads does not read your computer’s Downloads folder. Refreshing, closing the tab or removing a book discards its in-memory result.", "#/downloads", "Open downloads"]],
  ["privacy", "Privacy and storage", "What stays on your device",
    ["Browser conversion", "PageMink runs in your browser using WebAssembly. " + (sync
      ? "Conversion runs locally without an account. Signing in stores new Library books in your account."
      : "Books are never uploaded.")],
    ...(sync ? [["Sign-in checks", "When you ask for an email code, your browser sends a random device ID saved in this browser and a hashed fingerprint of browser and device details. We use them with your network address to stop abuse. Our own records of this are keyed hashes and are deleted after 30 days. Supabase, which runs sign-in, also receives your network address and browser details. If we ban someone for abuse, we keep the email address and hashed IDs tied to that ban until we lift it. We never use any of this for advertising. We collect none of it when you only convert books."],
      ["Accounts and synced books", "If you sign in, we keep your email address and each synced book with its title, author, file name, format and size. Deleting a book removes its file, title, author and name. Only its ID, format, size and dates stay, so that your other devices delete it too. If you ask for a code and never sign in, we delete the unfinished account after 7 days. We also count how much you download each day, for two days. Synced books are private to your account but not end-to-end encrypted, so whoever runs PageMink can technically access them."],
      ["Services we use", "Cloudflare serves this site, Supabase stores accounts and synced books in the EU (Ireland), and Resend sends sign-in emails. We do not sell your data or show ads."],
      ["Deleting your data", "Choose Account, then Delete account, to remove your account and synced books. Copies kept in this browser stay until you delete them here."],
      ["Your choices", "You can ask to see, correct, delete, limit or move your data, or object to how we use it. Email hello@pagemink.com. You can also complain to your data protection authority."]] : []),
    ["Visitor numbers", "On pagemink.com we count how often the pages are opened, and in how many visits a book was converted. These are daily totals. They hold no name, network address, book or ID, and nothing is saved in your browser for them. If your browser asks not to be tracked, it sends nothing. Cloudflare delivers this site, so it handles your network address. It shows us visitor totals and the addresses it blocked for abuse."],
    ["This tab", "Refreshing clears drafts, the queue and Downloads. Your theme and Library setting are saved in this browser."],
    ["Saved books", "Turn on Keep my books in this browser in Library to save new conversions. Turning it off leaves saved books in place.", "#/library", "Open Library"]],
  ["library", "Library", "Keep converted books",
    ["Save new results", "Saving is off by default. When enabled, Library keeps converted files in this browser across visits. Download a separate copy before clearing site data."],
    ["Find a book", "Search by title, author, file name or format. Select Preview to read the text or Download to save the file."],
    ["Remove books", "Delete removes one saved book. Delete all includes books hidden by your search." + (sync ? " When signed in, deleting synced books removes them across devices." : ""), "#/library", "Open Library"]],
  ["terms", "Terms of use", "Using PageMink",
    ["Agreement", "By using this site you accept these terms. If you do not, please do not use it. Last updated 27 December 2026."],
    ["Your books", "Convert and store only files you have the right to use. You keep all rights to them. You are responsible for following copyright law and the terms of the store you got a book from."],
    ["No DRM removal", "PageMink converts DRM-free files only. It does not remove or bypass copy protection, and you must not use it as part of doing so."],
    ...(sync ? [["Accounts", "Use your own email address. Do not try to get around sign-in checks or storage limits, store unlawful material or disrupt the service. You must be at least 16 to create an account. Automatic checks can refuse or ban a device or network that asks for many codes and does not use them. We may remove files or close accounts that break these terms. To ask a person to review a decision, email hello@pagemink.com."],
      ["Your library is private", "The library is for your own use. It cannot make public links, and it has daily limits. Do not share your account to pass books around."],
      ["Copyright", "Do not store files that infringe copyright. To report one, email hello@pagemink.com with: the work, where the file is, your name and contact details, a statement that you believe in good faith the use is not allowed, a statement under penalty of perjury that your notice is accurate and that you own the work or act for its owner, and your signature. A typed name is fine. We remove infringing files and close the accounts of repeat infringers. If your file was removed by mistake, reply and tell us why."],
      ["Keep your own copies", "Library sync is free and is not a backup. It may change, pause or stop. Keep a copy of every book that matters to you."]] : []),
    ["No warranty", "PageMink is provided as is, without warranty. A conversion can lose or change content, so check the result. As far as the law allows, we are not liable for lost files or other damage from using it. Nothing here limits liability that the law does not allow us to limit, or your rights as a consumer."],
    ["Software licence", "The source code is open under the MIT licence, which covers your use of the code.", "https://github.com/pagemink/PageMink/blob/main/LICENSE", "Read the licence"],
    ["Open-source packages", "PageMink is built with other people's open-source work.", "./licenses.txt", "Read their licences"],
    ["Trademarks", "Amazon and Kindle are trademarks of Amazon.com, Inc. or its affiliates. Kobo, Microsoft Word, Calibre and other names belong to their owners. PageMink is an independent project, not affiliated with or endorsed by any of them. The names only describe file formats and compatibility."],
    ["Changes", "We may update these terms. The date above shows the latest version."]],
  ["contact", "Contact", "Get in touch",
    ["Bugs and questions", "Open an issue on GitHub. Issues are public, so do not attach private books or personal details.", "https://github.com/pagemink/PageMink/issues", "Open GitHub issues"],
    ["Copyright, privacy and anything private", "Email hello@pagemink.com. Do not attach books.", "mailto:hello@pagemink.com", "hello@pagemink.com"]],
  ["terminal", "Command examples", "Use the command line",
    ["Convert one book", "The output extension selects the target format. Quote paths that contain spaces.", "code", 'pagemink convert "A Journey.azw3" "A Journey.epub"'],
    ["Convert EPUB to Word", "Use .docx for Word.", "code", "pagemink convert book.epub book.docx"],
    ["Set EPUB details", "Set details when converting Markdown to EPUB.", "code", 'pagemink convert notes.md notes.epub --title "Field notes" --author "A. Writer" --lang en'],
    ["Convert a directory", "Choose md or epub as the target. Use --out to write to a separate folder. The --force flag overwrites existing results, so leave it off to keep them.", "code", "pagemink batch ./books --to md --out ./converted"],
    ["Check a book", "List missing pictures, broken links and other faults in an EPUB.", "code", "pagemink check book.epub"],
    ["See what was kept", "Add --report to compare the result with the original.", "code", "pagemink convert book.epub book.docx --report"],
    ["Inspect a book", "Read metadata before converting an EPUB or Kindle file.", "#/cli", "Open copyable commands"]],
  ["help", "Troubleshooting", "Fix common problems",
    ["The file cannot be read", "Open the original in a reading app. Confirm it is a supported DRM-free file. If it is damaged, export a fresh copy. Renaming the extension does not convert the content."],
    ["Conversion fails", "Correct a flagged language code or title. If a large batch times out, convert one book at a time. For details run pagemink convert in a terminal."],
    ["Missing images", "Extract all files in the ZIP and keep their folder structure. For Markdown manuscripts with local images, convert the original file from the command line.", "#/cli", "View commands"]],
];

const $ = id => document.getElementById(id);
const search = $("doc-search");
const list = $("topics");
const picker = $("topic-select");
const article = $("article");
const path = topic => "#/docs/" + topic[0];
function node(tag, text, href) {
  const item = document.createElement(tag);
  item.textContent = text;
  if (href) item.href = href;
  return item;
}

let displayed;
let part = 0;
function render(topic, matches) {
  list.replaceChildren();
  picker.replaceChildren();
  picker.hidden = !matches.length;
  for (const item of matches) {
    const link = node("a", item[1], path(item));
    if (item === topic) link.setAttribute("aria-current", "page");
    list.append(link);
    picker.add(new Option(item[1], path(item), false, item === topic));
  }
  displayed = topic;
  part = 0;
  layout();
}

// Pack complete sections into the available reading area. Reflow when the
// sidebar toggles, the font loads, or a phone changes orientation.
function layout() {
  if (!article.clientHeight) return;
  article.replaceChildren();
  if (!displayed) {
    article.append(node("h3", "No topics found"), node("p", "Try a format like EPUB or a task like download."));
    return;
  }
  const topic = displayed;
  const title = node("h3", topic[2]);
  const body = node("div", "");
  body.className = "sections";
  const pager = node("nav", "");
  pager.setAttribute("aria-label", "Article pages");
  article.append(title, body, pager);
  const groups = [[]];
  for (const [heading, text, type, value] of topic.slice(3)) {
    const section = node("section", "");
    section.append(node("h4", heading), node("p", text));
    if (type === "code") section.append(node("pre", value));
    else if (type) section.append(node("a", value, type));
    body.append(section);
    if (body.scrollHeight > body.clientHeight + 1 && groups.at(-1).length) {
      groups.push([]);
      body.replaceChildren(section);
    }
    groups.at(-1).push(section);
  }
  part = Math.min(part, groups.length - 1);
  const index = topics.indexOf(topic);
  const previous = node("button", "‹ Previous");
  const next = node("button", "Next ›");
  const number = node("span", "");
  number.setAttribute("role","status");
  pager.append(previous, number, next);
  function show() {
    body.replaceChildren(...groups[part]);
    body.scrollTop = 0;
    previous.disabled = !part && !index;
    next.disabled = part === groups.length - 1 && index === topics.length - 1;
    number.textContent = groups.length > 1 ? `Page ${part+1} of ${groups.length}` : `Topic ${index+1} of ${topics.length}`;
  }
  previous.onclick = () => {
    if (!part) location.hash = path(topics[index-1]);
    else { part--; show(); }
  };
  next.onclick = () => {
    if (part === groups.length - 1) location.hash = path(topics[index+1]);
    else { part++; show(); }
  };
  show();
}
new ResizeObserver(layout).observe(article);
document.fonts.ready.then(layout);
export function showDocs(slug) {
  search.value = "";
  render(topics.find(item => item[0] === slug) || topics[0], topics);
}
picker.onchange = () => { location.hash = picker.value; };
search.oninput = () => {
  const query = search.value.toLowerCase().trim();
  const matches = topics.filter(item => item.flat().join(" ").toLowerCase().includes(query));
  render(matches[0], matches);
};
search.onkeydown = event => {
  if (event.key === "Enter" && picker.value) location.hash = picker.value;
};
