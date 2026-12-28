// Pasting a table into a note (dogfood 2026-10-19): HTML, TSV and the glued
// text a spec page with TeX formulas writes to the clipboard.

#include "markdown/MdMath.h"
#include "markdown/TablePaste.h"

#include <gtest/gtest.h>

using namespace heap::md;

namespace {

QStringList lines(const QString& s) {
  return s.split(QLatin1Char('\n'));
}

// What the owner pasted: the plain text of a 3GPP-style parameter table,
// formulas kept as $…$ and the cells run together.
const char* const kSpecSample =
    "Name\n"
    "    \n"
    "    \n"
    "\n"
    "FormatUnitRangeDimensionsSourceDescription$\\mathrm{I}^{\\mathrm{~UeEid}}$$\\textsf{integer}$$\\left[0,...,\\infty\\right]$$1$"
    "ID16218Ue identifier.$\\mathrm{P}^\\mathrm{~AnValue}$$\\textsf{enum}$$\\left[\\textsf{ACK},\n"
    "\\textsf{NACK},\n"
    "\\textsf{DTX}\\right]$$1$ID16218AN value from DL HARQ report.$\\mathrm{F}^\\mathrm{~NewTx}$$\\textsf{boolean}$"
    "$\\left[\\textsf{True},\\textsf{False}\\right]$$1$ID16218Flag indicates the new transmission from DL HARQ report.\n";

}  // namespace

TEST(TablePasteGlued, TheSpecSampleBecomesATable) {
  const QString md = gluedTableToMarkdown(QString::fromUtf8(kSpecSample));
  ASSERT_FALSE(md.isEmpty());
  const QStringList l = lines(md);
  ASSERT_EQ(l.size(), 5);  // header, rule, three rows
  EXPECT_EQ(l.at(0), QStringLiteral("| Name | Format | Unit | Range | Dimensions | Source | Description |"));
  EXPECT_EQ(l.at(1), QStringLiteral("| --- | --- | --- | --- | --- | --- | --- |"));
  EXPECT_TRUE(l.at(2).startsWith(QStringLiteral("| $\\mathrm{I}^{\\mathrm{~UeEid}}$ | $\\textsf{integer}$ |")));
  EXPECT_TRUE(l.at(2).endsWith(QStringLiteral("| ID16218 | Ue identifier. |")));
  // A formula over three lines is one cell on one line.
  EXPECT_TRUE(l.at(3).contains(QStringLiteral("$\\left[\\textsf{ACK}, \\textsf{NACK}, \\textsf{DTX}\\right]$")));
  EXPECT_TRUE(l.at(3).endsWith(QStringLiteral("| ID16218 | AN value from DL HARQ report. |")));
  EXPECT_TRUE(l.at(4).endsWith(QStringLiteral("| ID16218 | Flag indicates the new transmission from DL HARQ report. |")));
  // Every row as wide as the header.
  for(const QString& row : l) {
    EXPECT_EQ(row.count(QLatin1Char('|')), 8) << row.toStdString();
  }
  // And it is what a paste of that text makes.
  EXPECT_EQ(tableMarkdownForPaste(QString(), QString::fromUtf8(kSpecSample)), md);
}

TEST(TablePasteGlued, TheSampleFormulasTypeset) {
  // The cells' TeX draws rather than showing as marked source.
  for(const char* tex : {"\\mathrm{I}^{\\mathrm{~UeEid}}",
                         "\\textsf{integer}",
                         "\\left[0,...,\\infty\\right]",
                         "\\left[\\textsf{ACK}, \\textsf{NACK}, \\textsf{DTX}\\right]"}) {
    const MathRender r = renderMath(QString::fromUtf8(tex));
    EXPECT_TRUE(r.ok) << tex;
  }
  EXPECT_TRUE(renderMath(QStringLiteral("\\left[0,...,\\infty\\right]")).plain.contains(QChar(0x221E)));
}

TEST(TablePasteGlued, OrdinaryTextIsLeftAlone) {
  for(const char* text : {"Plain words, nothing more.",
                          "It costs $5 and then $10 more.",
                          "echo $HOME $PATH",
                          "Price list\nThe total is $x$ for one item. Then $y$ for two.",
                          "$a$ $b$",
                          "Name\nValue $x$ only once"}) {
    EXPECT_TRUE(gluedTableToMarkdown(QString::fromUtf8(text)).isEmpty()) << text;
    EXPECT_TRUE(tableMarkdownForPaste(QString(), QString::fromUtf8(text)).isEmpty()) << text;
  }
}

TEST(TablePasteTsv, SpreadsheetRows) {
  const QString md = tsvToMarkdown(QStringLiteral("Name\tType\nid\tint\nflag|x\tbool\n"));
  EXPECT_EQ(md, QStringLiteral("| Name | Type |\n| --- | --- |\n| id | int |\n| flag\\|x | bool |"));
  // A quoted cell holds a line break, as Excel writes it.
  EXPECT_EQ(lines(tsvToMarkdown(QStringLiteral("a\tb\n\"one\ntwo\"\t3"))).at(2), QStringLiteral("| one two | 3 |"));
}

TEST(TablePasteTsv, NotATable) {
  EXPECT_TRUE(tsvToMarkdown(QStringLiteral("one line\twith a tab")).isEmpty());
  EXPECT_TRUE(tsvToMarkdown(QStringLiteral("a\tb\nc\td\te")).isEmpty());  // ragged
  EXPECT_TRUE(tsvToMarkdown(QStringLiteral("no tabs\nat all")).isEmpty());
  // Code indented with tabs is code, not a table with an empty first column.
  EXPECT_TRUE(tsvToMarkdown(QStringLiteral("\tindented code\n\tmore code")).isEmpty());
}

TEST(TablePasteHtml, PlainTable) {
  const QString html = QStringLiteral(
      "<html><body><!--StartFragment--><p>Before</p><table><thead><tr><th>Name</th><th>Type</th></tr></thead>"
      "<tbody><tr><td><p>id</p></td><td>int &amp; long</td></tr><tr><td>a<br>b</td><td>x|y</td></tr></tbody></table>"
      "<p>After</p><!--EndFragment--></body></html>");
  EXPECT_EQ(htmlTablesToMarkdown(html),
            QStringLiteral("Before\n\n| Name | Type |\n| --- | --- |\n| id | int & long |\n| a b | x\\|y |\n\nAfter"));
}

TEST(TablePasteHtml, SpansTakeTheirRoom) {
  const QString html = QStringLiteral(
      "<table><tr><th colspan=\"2\">Range</th><th>Unit</th></tr>"
      "<tr><td rowspan=2>A</td><td>1</td><td>ms</td></tr>"
      "<tr><td>2</td><td>s</td></tr></table>");
  const QStringList l = lines(htmlTablesToMarkdown(html));
  ASSERT_EQ(l.size(), 4);
  EXPECT_EQ(l.at(0), QStringLiteral("| Range |  | Unit |"));
  EXPECT_EQ(l.at(2), QStringLiteral("| A | 1 | ms |"));
  EXPECT_EQ(l.at(3), QStringLiteral("|  | 2 | s |"));
}

TEST(TablePasteHtml, KatexKeepsItsTex) {
  // KaTeX: MathML with the TeX annotation, and the drawn copy hidden from
  // readers; the formula comes once, as $…$.
  const QString html = QStringLiteral(
      "<table><tr><th>Name</th><th>Format</th></tr><tr><td><span class=\"katex\"><span class=\"katex-mathml\">"
      "<math><semantics><mrow><msup><mi mathvariant=\"normal\">I</mi></msup></mrow>"
      "<annotation encoding=\"application/x-tex\">\\mathrm{I}^{\\mathrm{~UeEid}}</annotation></semantics></math></span>"
      "<span class=\"katex-html\" aria-hidden=\"true\"><span class=\"base\"><span class=\"mord\">I</span></span></span></span></td>"
      "<td><script type=\"math/tex\">\\textsf{integer}</script></td></tr></table>");
  const QStringList l = lines(htmlTablesToMarkdown(html));
  ASSERT_EQ(l.size(), 3);
  EXPECT_EQ(l.at(2), QStringLiteral("| $\\mathrm{I}^{\\mathrm{~UeEid}}$ | $\\textsf{integer}$ |"));
}

TEST(TablePasteHtml, NoTableNoConversion) {
  EXPECT_TRUE(htmlTablesToMarkdown(QStringLiteral("<p>Just <b>text</b></p>")).isEmpty());
  // A selection inside one cell is a word, not a table.
  EXPECT_TRUE(htmlTablesToMarkdown(QStringLiteral("<table><tr><td>word</td></tr></table>")).isEmpty());
  EXPECT_TRUE(tableMarkdownForPaste(QStringLiteral("<p>x</p>"), QStringLiteral("x")).isEmpty());
}

TEST(TablePasteHtml, HtmlWinsOverText) {
  const QString html = QStringLiteral("<table><tr><td>a</td><td>b</td></tr><tr><td>1</td><td>2</td></tr></table>");
  EXPECT_EQ(tableMarkdownForPaste(html, QStringLiteral("ab12")), QStringLiteral("| a | b |\n| --- | --- |\n| 1 | 2 |"));
}

// Review 2026-10-19: a <caption> was dropped with the text between cells.
TEST(TablePasteHtml, TheCaptionIsTheParagraphAbove) {
  const QString html = QStringLiteral(
      "<p>Before</p><table><caption>Table 7.1 &ndash; Fields</caption><tr><th>a</th><th>b</th></tr>"
      "<tr><td>1</td><td>2</td></tr></table>");
  EXPECT_EQ(htmlTablesToMarkdown(html), QStringLiteral("Before\n\nTable 7.1 – Fields\n\n| a | b |\n| --- | --- |\n| 1 | 2 |"));
  // Stray words between rows are kept too, not lost.
  const QString stray = QStringLiteral("<table>note<tr><td>a</td><td>b</td></tr><tr><td>1</td><td>2</td></tr></table>");
  EXPECT_EQ(htmlTablesToMarkdown(stray), QStringLiteral("note\n\n| a | b |\n| --- | --- |\n| 1 | 2 |"));
}

// A table that lays out a page - one column, or cells of paragraphs, lists,
// code - pastes as it is rather than flattened into one-line cells.
TEST(TablePasteHtml, LayoutTablesPasteAsTheyAre) {
  const QStringList layouts{
      QStringLiteral("<table><tr><td><p>One</p><p>Two</p></td><td>side</td></tr><tr><td>x</td><td>y</td></tr></table>"),
      QStringLiteral("<table><tr><td><ul><li>a</li><li>b</li></ul></td><td>side</td></tr><tr><td>x</td><td>y</td></tr></table>"),
      QStringLiteral("<table><tr><td><pre>int x;\nint y;</pre></td><td>side</td></tr><tr><td>x</td><td>y</td></tr></table>"),
      QStringLiteral("<table><tr><td><table><tr><td>in</td><td>ner</td></tr></table></td><td>s</td></tr></table>"),
      QStringLiteral("<table><tr><td>Only</td></tr><tr><td>one</td></tr><tr><td>column</td></tr></table>"),
  };
  for(const QString& html : layouts) {
    EXPECT_TRUE(htmlTablesToMarkdown(html).isEmpty()) << html.toStdString();
    EXPECT_TRUE(tableMarkdownForPaste(html, QStringLiteral("plain")).isEmpty()) << html.toStdString();
  }
  // One <p> per cell is how editors wrap a cell's text: still data.
  EXPECT_FALSE(htmlTablesToMarkdown(QStringLiteral("<table><tr><td><p>a</p></td><td><p>b</p></td></tr></table>")).isEmpty());
}

// Code aligned with tabs is code: Ctrl+V of it is the code.
TEST(TablePasteTsv, CodeIsNotATable) {
  for(const char* text : {"int\tfoo;\nchar\tbar;",
                          "struct A {\n\tint\tx;\n}",
                          "#include\t<a>\n#include\t<b>",
                          "a\tb // one\nc\td // two",
                          "    x\ty\n    z\tw",
                          "call\tf(x)\ncall\tg(y)"}) {
    EXPECT_TRUE(tsvToMarkdown(QString::fromUtf8(text)).isEmpty()) << text;
    EXPECT_TRUE(tableMarkdownForPaste(QString(), QString::fromUtf8(text)).isEmpty()) << text;
  }
  // A spreadsheet with a link and a unit in brackets is still a table.
  EXPECT_FALSE(tsvToMarkdown(QStringLiteral("Site\tLatency (ms)\nhttps://a.example\t12\n")).isEmpty());
}

// The glued reading needs strong evidence: prose with dollars and a short
// "header" stays prose.
TEST(TablePasteGlued, WeakEvidenceIsNotATable) {
  for(const char* text : {"Cost Price\n$a$ $b$ first $c$ $d$ second",
                          "Name\nValue\nUnit\n$5$ $6$ apples $7$ $8$ pears",
                          "Price\tTotal\n$x$ $y$ one $z$ $w$ two"}) {
    EXPECT_TRUE(gluedTableToMarkdown(QString::fromUtf8(text)).isEmpty()) << text;
  }
}

// A huge clipboard is never parsed: Ctrl+V of a whole file stays instant.
TEST(TablePasteTsv, AHugeClipboardIsPlain) {
  QString big;
  while(big.size() <= 256 * 1024) {
    big += QStringLiteral("a\tb\n");
  }
  EXPECT_TRUE(tableMarkdownForPaste(QString(), big).isEmpty());
  EXPECT_FALSE(tableMarkdownForPaste(QString(), QStringLiteral("a\tb\nc\td")).isEmpty());
}

// E2-1: a spreadsheet's 6000 short rows fit under 256 KB, and as a pipe
// table hung the rich editor. Past 500 rows the paste is plain text.
TEST(TablePasteTsv, MoreThanFiveHundredRowsIsPlain) {
  const auto rows = [](int n) {
    QString text;
    for(int r = 0; r < n; ++r) {
      text += QStringLiteral("r%1\tvalue %1\tw%1\n").arg(r);
    }
    return text;
  };
  EXPECT_FALSE(tableMarkdownForPaste(QString(), rows(500)).isEmpty());
  EXPECT_TRUE(tableMarkdownForPaste(QString(), rows(501)).isEmpty());
  EXPECT_TRUE(tableMarkdownForPaste(QString(), rows(6000)).isEmpty());
  QString html = QStringLiteral("<table>");
  for(int r = 0; r < 501; ++r) {
    html += QStringLiteral("<tr><td>%1</td><td>x</td></tr>").arg(r);
  }
  html += QStringLiteral("</table>");
  EXPECT_TRUE(tableMarkdownForPaste(html, QStringLiteral("a\tb")).isEmpty());
}

TEST(TablePasteHtml, BrokenHtmlDoesNotHang) {
  EXPECT_NO_THROW(htmlTablesToMarkdown(QStringLiteral("<table><tr><td>a<td>b<tr><td>c<td")));
  EXPECT_NO_THROW(htmlTablesToMarkdown(QStringLiteral("<table><math><annotation")));
  EXPECT_NO_THROW(htmlTablesToMarkdown(QStringLiteral("<table><style>td{}")));
  const QString unclosed = htmlTablesToMarkdown(QStringLiteral("<table><tr><td>a<td>b<tr><td>c<td>d"));
  EXPECT_EQ(unclosed, QStringLiteral("| a | b |\n| --- | --- |\n| c | d |"));
}

TEST(RichHtmlToMarkdown, ConvertsHeadingsFormattingCodeLinksAndLists) {
  const QString html = QStringLiteral(
      "<!--StartFragment--><h1>Title</h1>"
      "<p>Hello <strong>bold</strong>, <em>italic</em>, <del>old</del>, and <code>x()</code>.</p>"
      "<p>See <a href=\"https://example.com\">Docs</a>.</p>"
      "<ul><li>one</li><li>two</li></ul>"
      "<ol><li>first</li><li>second</li></ol>"
      "<blockquote><p>quoted</p></blockquote>"
      "<pre><code class=\"language-cpp\">int main() {}</code></pre>"
      "<hr/><!--EndFragment-->");
  const QString md = richHtmlToMarkdown(html);
  EXPECT_TRUE(md.contains(QStringLiteral("# Title"))) << md.toStdString();
  EXPECT_TRUE(md.contains(QStringLiteral("**bold**"))) << md.toStdString();
  EXPECT_TRUE(md.contains(QStringLiteral("*italic*"))) << md.toStdString();
  EXPECT_TRUE(md.contains(QStringLiteral("~~old~~"))) << md.toStdString();
  EXPECT_TRUE(md.contains(QStringLiteral("`x()`"))) << md.toStdString();
  EXPECT_TRUE(md.contains(QStringLiteral("[Docs](https://example.com)"))) << md.toStdString();
  EXPECT_TRUE(md.contains(QStringLiteral("- one"))) << md.toStdString();
  EXPECT_TRUE(md.contains(QStringLiteral("1. first"))) << md.toStdString();
  EXPECT_TRUE(md.contains(QStringLiteral("> quoted"))) << md.toStdString();
  EXPECT_TRUE(md.contains(QStringLiteral("```cpp\nint main() {}\n```"))) << md.toStdString();
  EXPECT_TRUE(md.contains(QStringLiteral("---"))) << md.toStdString();
}

TEST(RichHtmlToMarkdown, IgnoresPlainTextHtml) {
  EXPECT_TRUE(richHtmlToMarkdown(QStringLiteral("<div>plain text</div>")).isEmpty());
  EXPECT_TRUE(richHtmlToMarkdown(QStringLiteral("<span>no tags</span>")).isEmpty());
  EXPECT_TRUE(richHtmlToMarkdown(QString()).isEmpty());
}
