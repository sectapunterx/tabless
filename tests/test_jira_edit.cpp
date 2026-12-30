// Writing a ticket's content back to Jira (owner item 16, 2026-10-23): the
// markdown → ADF / wiki conversions with their read-back check, the Smart
// Checklist line edits, and JiraProvider::editContent's requests on Cloud
// and on Server / Data Center against a local fake server.

#include "FakeHttpServer.h"

#include "integrations/JiraContentWrite.h"
#include "integrations/JiraFieldDefaults.h"
#include "integrations/JiraProvider.h"
#include "integrations/SmartChecklist.h"
#include "integrations/SmartChecklistEdit.h"
#include "integrations/TicketForm.h"
#include "markdown/JiraWiki.h"

#include <QCoreApplication>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QTemporaryDir>

#include <gtest/gtest.h>

namespace {

namespace sc = heap::integrations::smartchecklist;
using heap::integrations::ContentEdit;
using heap::integrations::ContentEditResult;
using heap::integrations::JiraDeployment;
using heap::integrations::JiraProvider;
using heap::testing::FakeHttpServer;

QJsonObject para(const QJsonArray& content) {
  return QJsonObject{{QStringLiteral("type"), QStringLiteral("paragraph")}, {QStringLiteral("content"), content}};
}

QJsonObject text(const QString& s) {
  return QJsonObject{{QStringLiteral("type"), QStringLiteral("text")}, {QStringLiteral("text"), s}};
}

QJsonObject doc(const QJsonArray& content) {
  return QJsonObject{{QStringLiteral("type"), QStringLiteral("doc")}, {QStringLiteral("version"), 1}, {QStringLiteral("content"), content}};
}

QString render(const QJsonObject& adf) {
  return heap::integrations::jiraAdfToMarkdown(QJsonDocument(adf).toJson(QJsonDocument::Compact));
}

}  // namespace

// ── Smart Checklist: one line changes, the rest stays as it was ──

TEST(SmartChecklistEdit, StateChangesOnlyThatLineUnknownLinesHeadersDetailsKept) {
  const QString list =
      QStringLiteral("## Before release\r\n- write notes\r\n> the short ones\r\nnot an item at all\r\n\r\n- [ ] tag it\r\n~ build\r\n");
  sc::Edit e;
  e.op = sc::Edit::Op::State;
  e.index = 1;
  e.state = QStringLiteral("done");
  sc::EditResult r = sc::applyEdit(list, e);
  ASSERT_TRUE(r.ok) << r.reason.toStdString();
  EXPECT_EQ(
      r.text,
      QStringLiteral("## Before release\r\n+ write notes\r\n> the short ones\r\nnot an item at all\r\n\r\n- [ ] tag it\r\n~ build\r\n"));
  EXPECT_EQ(r.items.at(1).toObject().value(QStringLiteral("details")).toString(), QStringLiteral("the short ones"));

  // A task-list line stays one: only the mark changes.
  e.index = 2;
  r = sc::applyEdit(list, e);
  ASSERT_TRUE(r.ok);
  EXPECT_TRUE(r.text.contains(QStringLiteral("- [x] tag it\r\n")));
  e.state = QStringLiteral("progress");
  EXPECT_TRUE(sc::applyEdit(list, e).text.contains(QStringLiteral("- [~] tag it")));
  e.state = QStringLiteral("skipped");
  EXPECT_TRUE(sc::applyEdit(list, e).text.contains(QStringLiteral("x tag it")));
  e.index = 3;
  e.state = QStringLiteral("todo");
  EXPECT_TRUE(sc::applyEdit(list, e).text.contains(QStringLiteral("\r\n- build\r\n")));
}

TEST(SmartChecklistEdit, TextAndAdd) {
  const QString list = QStringLiteral("# Steps\n\\+ escaped done\n- two\n");
  sc::Edit e;
  e.op = sc::Edit::Op::Text;
  e.index = 1;
  e.text = QStringLiteral("  renamed  ");
  sc::EditResult r = sc::applyEdit(list, e);
  ASSERT_TRUE(r.ok) << r.reason.toStdString();
  EXPECT_EQ(r.text, QStringLiteral("# Steps\n\\+ renamed\n- two\n"));
  EXPECT_EQ(r.items.at(1).toObject().value(QStringLiteral("state")).toString(), QStringLiteral("done"));

  e.op = sc::Edit::Op::Add;
  e.text = QStringLiteral("three");
  r = sc::applyEdit(list, e);
  ASSERT_TRUE(r.ok);
  EXPECT_EQ(r.text, QStringLiteral("# Steps\n\\+ escaped done\n- two\n- three\n")) << "the list's trailing newline moved";
  EXPECT_EQ(r.items.size(), 4);

  // Into an empty list.
  r = sc::applyEdit(QString(), e);
  ASSERT_TRUE(r.ok);
  EXPECT_EQ(r.text, QStringLiteral("- three"));
}

TEST(SmartChecklistEdit, RefusesWhatWouldNotReadBackAsMeant) {
  const QString list = QStringLiteral("# Steps\n- one\n");
  sc::Edit e;
  e.op = sc::Edit::Op::State;
  e.index = 0;
  e.state = QStringLiteral("done");
  EXPECT_EQ(sc::applyEdit(list, e).reason, QStringLiteral("header"));
  e.index = 5;
  EXPECT_EQ(sc::applyEdit(list, e).reason, QStringLiteral("index"));
  e.index = 1;
  e.state = QStringLiteral("[x]");
  EXPECT_EQ(sc::applyEdit(list, e).reason, QStringLiteral("state"));
  e.state = QStringLiteral("x");
  EXPECT_EQ(sc::applyEdit(list, e).reason, QStringLiteral("state")) << "one letter reads back as no status";
  e.op = sc::Edit::Op::Text;
  e.text = QStringLiteral("two\nlines");
  EXPECT_EQ(sc::applyEdit(list, e).reason, QStringLiteral("text"));
  // A text that reads as a status mark would change the item's status.
  e.text = QStringLiteral("[x] sneaky");
  EXPECT_EQ(sc::applyEdit(list, e).reason, QStringLiteral("roundTrip"));
}

TEST(SmartChecklistEdit, CustomStatusesWrittenInBracketsCheckedByCategory) {
  const QString list = QStringLiteral("- [IN QA] one\n> note\n+ [PASSED] two\n- [ ] three\n* four");
  sc::Edit e;
  e.op = sc::Edit::Op::State;
  // An unchecked custom status, by its words or its given category.
  e.index = 3;
  e.state = QStringLiteral("Waiting for review");
  sc::EditResult r = sc::applyEdit(list, e);
  ASSERT_TRUE(r.ok) << r.reason.toStdString();
  EXPECT_TRUE(r.text.endsWith(QStringLiteral("\n- [Waiting for review] four")));
  EXPECT_EQ(r.items.at(3).toObject().value(QStringLiteral("statusName")).toString(), QStringLiteral("Waiting for review"));
  EXPECT_EQ(r.items.at(3).toObject().value(QStringLiteral("category")).toString(), QStringLiteral("problem"));
  // A checked one: "+"; a task-list line becomes a plain one.
  e.index = 2;
  e.state = QStringLiteral("Accepted by PO");
  e.category = QStringLiteral("done");
  r = sc::applyEdit(list, e);
  ASSERT_TRUE(r.ok) << r.reason.toStdString();
  EXPECT_TRUE(r.text.contains(QStringLiteral("\n+ [Accepted by PO] three\n")));
  EXPECT_EQ(r.items.at(2).toObject().value(QStringLiteral("state")).toString(), QStringLiteral("done"));
  // One custom status to another, then back to a built-in: the old name goes.
  e.index = 0;
  e.state = QStringLiteral("PASSED");
  e.category.clear();
  r = sc::applyEdit(list, e);
  ASSERT_TRUE(r.ok) << r.reason.toStdString();
  EXPECT_TRUE(r.text.startsWith(QStringLiteral("+ [PASSED] one\n> note\n")));
  EXPECT_EQ(r.items.at(0).toObject().value(QStringLiteral("details")).toString(), QStringLiteral("note"));
  e.state = QStringLiteral("To Do");
  r = sc::applyEdit(list, e);
  ASSERT_TRUE(r.ok);
  EXPECT_TRUE(r.text.startsWith(QStringLiteral("- one\n")));
  EXPECT_EQ(r.items.at(0).toObject().value(QStringLiteral("statusName")).toString(), QStringLiteral("To Do"));
  e.state = QStringLiteral("done");  // the old word still works
  EXPECT_TRUE(sc::applyEdit(list, e).text.startsWith(QStringLiteral("+ one\n")));
  // The text of an item with a custom status: the status stays.
  e.op = sc::Edit::Op::Text;
  e.index = 1;
  e.text = QStringLiteral("two, again");
  r = sc::applyEdit(list, e);
  ASSERT_TRUE(r.ok) << r.reason.toStdString();
  EXPECT_TRUE(r.text.contains(QStringLiteral("\n+ [PASSED] two, again\n")));
  EXPECT_EQ(r.items.at(1).toObject().value(QStringLiteral("statusName")).toString(), QStringLiteral("PASSED"));
}

TEST(SmartChecklistEdit, PropertyShapes) {
  QString t;
  EXPECT_TRUE(sc::textOfPropertyValue(QJsonValue(QStringLiteral("- a")), &t));
  EXPECT_EQ(t, QStringLiteral("- a"));
  const QJsonObject wrapped{{QStringLiteral("value"), QStringLiteral("- a")}, {QStringLiteral("rev"), 3}};
  EXPECT_TRUE(sc::textOfPropertyValue(wrapped, &t));
  const QJsonObject back = sc::withPropertyText(wrapped, QStringLiteral("+ a")).toObject();
  EXPECT_EQ(back.value(QStringLiteral("value")).toString(), QStringLiteral("+ a"));
  EXPECT_EQ(back.value(QStringLiteral("rev")).toInt(), 3) << "another key of the property was lost";
  // Item objects are read, never written.
  EXPECT_FALSE(sc::textOfPropertyValue(QJsonArray{QJsonObject{{QStringLiteral("name"), QStringLiteral("a")}}}, &t));
  EXPECT_FALSE(sc::textOfPropertyValue(QJsonValue(QStringLiteral(R"([{"name":"a"}])")), &t));
}

// ── markdown → ADF (Cloud) ──

TEST(JiraEditAdf, CommonMarkdownReadsBackTheSame) {
  const QString md = QStringLiteral(
      "# Title\n\nSome **bold**, *em*, ~~gone~~, `code` and a [link](https://x.io).\n\n"
      "- one\n- two\n  - nested\n\n1. first\n2. second\n\n- [ ] open\n- [x] closed\n\n"
      "```cpp\nint x = 1;\n\nreturn x;\n```\n\n> quoted\n\n---\n\n| a | b |\n| --- | --- |\n| 1 | 2 |");
  const QJsonObject adf = heap::integrations::markdownToAdf(md);
  EXPECT_EQ(heap::integrations::markdownForCompare(render(adf)), heap::integrations::markdownForCompare(md)) << render(adf).toStdString();
  const heap::integrations::JiraTextWrite w = heap::integrations::jiraDescriptionForCloud(md, QJsonValue(QJsonValue::Null));
  EXPECT_TRUE(w.ok) << w.reason.toStdString() << " " << w.detail.toStdString();
}

TEST(JiraEditAdf, UnchangedBlocksAreSentBackAsTheyWereEvenWhatMarkdownCannotSay) {
  const QJsonObject mention{
      {QStringLiteral("type"), QStringLiteral("mention")},
      {QStringLiteral("attrs"),
       QJsonObject{{QStringLiteral("id"), QStringLiteral("acc-9")}, {QStringLiteral("text"), QStringLiteral("@Ann")}}}};
  const QJsonObject panel{{QStringLiteral("type"), QStringLiteral("expand")},
                          {QStringLiteral("attrs"), QJsonObject{{QStringLiteral("title"), QStringLiteral("Logs")}}},
                          {QStringLiteral("content"), QJsonArray{para({text(QStringLiteral("hidden"))})}}};
  const QJsonObject current =
      doc({para({text(QStringLiteral("Ask ")), mention, text(QStringLiteral(" first."))}), panel, para({text(QStringLiteral("Old."))})});
  const QString shown = render(current);
  const QString edited = QString(shown).replace(QStringLiteral("Old."), QStringLiteral("New."));
  heap::integrations::JiraTextWrite w = heap::integrations::jiraDescriptionForCloud(edited, current);
  ASSERT_TRUE(w.ok) << w.reason.toStdString() << " " << w.detail.toStdString();
  const QJsonArray content = w.value.toObject().value(QStringLiteral("content")).toArray();
  ASSERT_EQ(content.size(), 3);
  EXPECT_EQ(content.at(0).toObject(), current.value(QStringLiteral("content")).toArray().at(0).toObject())
      << "the mention's block was rebuilt";
  EXPECT_EQ(content.at(1).toObject(), panel);
  EXPECT_EQ(w.stored, edited);

  // Editing the paragraph with the mention would make it plain "@Ann": refused.
  const QString touched = QString(shown).replace(QStringLiteral("first."), QStringLiteral("before."));
  w = heap::integrations::jiraDescriptionForCloud(touched, current);
  EXPECT_FALSE(w.ok);
  EXPECT_EQ(w.reason, QStringLiteral("lossy"));
  EXPECT_EQ(w.detail, QStringLiteral("@Ann"));

  // Deleting it is no loss of form: allowed.
  QStringList lines = shown.split(QLatin1Char('\n'));
  lines.removeFirst();
  w = heap::integrations::jiraDescriptionForCloud(lines.join(QLatin1Char('\n')).trimmed(), current);
  EXPECT_TRUE(w.ok) << w.reason.toStdString();
}

TEST(JiraEditAdf, AFileCannotBeMadeFromMarkdown) {
  const heap::integrations::JiraTextWrite w =
      heap::integrations::jiraDescriptionForCloud(QStringLiteral("Look:\n\n![shot](shot.png)"), QJsonValue(QJsonValue::Null));
  EXPECT_FALSE(w.ok);
  EXPECT_EQ(w.reason, QStringLiteral("image"));
  // A picture from the web is fine.
  EXPECT_TRUE(heap::integrations::jiraDescriptionForCloud(QStringLiteral("![shot](https://x.io/a.png)"), QJsonValue(QJsonValue::Null)).ok);
}

TEST(JiraEditAdf, EmptyClearsTheDescription) {
  const heap::integrations::JiraTextWrite w =
      heap::integrations::jiraDescriptionForCloud(QString(), doc({para({text(QStringLiteral("x"))})}));
  ASSERT_TRUE(w.ok);
  EXPECT_TRUE(w.value.isNull());
}

// ── markdown → wiki (Server / Data Center) ──

TEST(JiraEditWiki, CommonMarkdownBecomesWiki) {
  EXPECT_EQ(heap::integrations::markdownToJiraWiki(
                QStringLiteral("## Head\n\nSome **bold**, *em* and `code` [here](https://x.io).\n\n- a\n  - b\n1. c")),
            QStringLiteral("h2. Head\n\nSome *bold*, _em_ and {{code}} [here|https://x.io].\n\n* a\n** b\n# c"));
  EXPECT_EQ(heap::integrations::markdownToJiraWiki(QStringLiteral("```java\nint x;\n```")), QStringLiteral("{code:java}\nint x;\n{code}"));
  EXPECT_EQ(heap::integrations::markdownToJiraWiki(QStringLiteral("| a | b |\n| --- | --- |\n| 1 | 2 |")),
            QStringLiteral("||a||b||\n|1|2|"));
}

TEST(JiraEditWiki, UnchangedChunksKeepTheirMarkupChangedOnesAreChecked) {
  const QString current =
      QStringLiteral("h2. Plan\n\n{panel:title=Careful}\nDo not\n\nskip this\n{panel}\n\nAsk [~ann] first.\n\nOld line.");
  const QString shown = heap::md::jiraWikiToMarkdown(current);
  heap::integrations::JiraTextWrite w = heap::integrations::jiraDescriptionForServer(
      QString(shown).replace(QStringLiteral("Old line."), QStringLiteral("New *line*.")), current);
  ASSERT_TRUE(w.ok) << w.reason.toStdString() << " " << w.detail.toStdString();
  EXPECT_EQ(w.value.toString(),
            QStringLiteral("h2. Plan\n\n{panel:title=Careful}\nDo not\n\nskip this\n{panel}\n\nAsk [~ann] first.\n\nNew _line_."));

  w = heap::integrations::jiraDescriptionForServer(QString(shown).replace(QStringLiteral("first."), QStringLiteral("later.")), current);
  EXPECT_FALSE(w.ok);
  EXPECT_EQ(w.reason, QStringLiteral("lossy"));
  EXPECT_EQ(w.detail, QStringLiteral("@ann"));

  // Markdown characters that Jira reads as its own markup.
  w = heap::integrations::jiraDescriptionForServer(QStringLiteral("Use {toc} here"), QString());
  EXPECT_FALSE(w.ok);
  EXPECT_EQ(w.reason, QStringLiteral("roundTrip"));
}

TEST(JiraEditUsers, AssignableSearchAnswer) {
  const QByteArray cloud =
      R"([{"accountId":"a1","displayName":"Ann","emailAddress":"a@x.io","active":true},{"accountId":"a2","displayName":"Old","active":false}])";
  const QVariantList users = heap::integrations::parseJiraAssignableUsers(cloud, false);
  ASSERT_EQ(users.size(), 1);
  EXPECT_EQ(users.at(0).toMap().value(QStringLiteral("id")).toString(), QStringLiteral("a1"));
  const QVariantList server =
      heap::integrations::parseJiraAssignableUsers(R"([{"name":"ann","key":"JIRAUSER1","displayName":"Ann"}])", true);
  ASSERT_EQ(server.size(), 1);
  EXPECT_EQ(server.at(0).toMap().value(QStringLiteral("id")).toString(), QStringLiteral("ann"));
}

// ── the provider's requests ──

class JiraEditNetwork : public ::testing::Test {
 protected:
  void SetUp() override {
    JiraProvider::resetSiteCachesForTesting();
  }

  void TearDown() override {
    JiraProvider::resetSiteCachesForTesting();
  }

  static void SetUpTestSuite() {
    if(QCoreApplication::instance() == nullptr) {
      static int argc = 1;
      static char arg0[] = "heap_jira_tests";
      static char* argv[] = {arg0, nullptr};
      new QCoreApplication(argc, argv);
    }
  }

  static ContentEditResult run(
      JiraProvider& p, const ContentEdit& e, const JiraProvider::TicketCurrent& current = [] {
        return true;
      }) {
    ContentEditResult out;
    bool done = false;
    // Scoped to this call: the lambda holds this frame's locals, and the
    // provider outlives it across several run()s in one test.
    const QMetaObject::Connection c =
        QObject::connect(&p, &heap::integrations::IntegrationProvider::contentEdited, &p, [&](const ContentEditResult& r) {
          EXPECT_FALSE(done) << "contentEdited fired twice for one edit";
          out = r;
          done = true;
        });
    p.editContent(e, current);
    EXPECT_TRUE(heap::testing::waitFor(done)) << "contentEdited never arrived";
    QObject::disconnect(c);
    return out;
  }
};

TEST(JiraTicketFields, DefaultsAreScopedAndDoNotReplaceMoreRecentEdits) {
  namespace prefs = heap::integrations::jiraFields;
  const QTemporaryDir tmp;
  ASSERT_TRUE(tmp.isValid());
  const auto scope = prefs::scope("profile-a/site-a/user-a", "PAY", "7");
  const auto values = QJsonDocument::fromJson(R"({"reporter":{"kind":"user","value":"max"},"labels":{"hidden":true}})").object();
  ASSERT_TRUE(prefs::write(tmp.path(), scope, {}, values));
  EXPECT_EQ(prefs::read(tmp.path(), scope), values);
  for(const auto& key : {prefs::scope("profile-b/site-a/user-a", "PAY", "7"),
                         prefs::scope("profile-a/site-b/user-a", "PAY", "7"),
                         prefs::scope("profile-a/site-a/user-b", "PAY", "7"),
                         prefs::scope("profile-a/site-a/user-a", "PAY", "8"),
                         prefs::scope("profile-a/site-a/user-a", "OPS", "7")}) {
    EXPECT_TRUE(prefs::read(tmp.path(), key).isEmpty());
  }
  EXPECT_FALSE(prefs::write(tmp.path(), scope, {}, {}));
  EXPECT_FALSE(prefs::write(tmp.path(), scope, values, {{"description", QString(270000, QChar('X'))}}));
  EXPECT_EQ(prefs::read(tmp.path(), scope), values);
  ASSERT_TRUE(prefs::write(tmp.path(), scope, values, {}));
  EXPECT_TRUE(prefs::read(tmp.path(), scope).isEmpty());
}

TEST(JiraTicketFields, DefaultsAndDateFieldsUseTheProjectsSchemaAndRespectReadOnlyFields) {
  namespace form = heap::integrations::tickets;
  const auto raw = QJsonDocument::fromJson(R"([
    {"fieldId":"reporter","name":"Reporter","required":true,"hasDefaultValue":true,"defaultValue":{"displayName":"Alex"}},
    {"fieldId":"assignee","name":"Assignee","schema":{"type":"user"}},
    {"fieldId":"customfield_17582","name":"Start","schema":{"type":"any","custom":"corp:jpo-custom-field-baseline-start"}},
    {"fieldId":"duedate","schema":{"type":"string"}},
    {"fieldId":"customfield_12","name":"Calculated","schema":{"type":"number"},"operations":[]}
  ])")
                       .array();
  for(const auto server : {true, false}) {
    const auto fields = form::fields(raw, true, server);
    ASSERT_EQ(fields.size(), 5);
    EXPECT_TRUE(fields.first().toObject().value("mandatory").toBool());
    EXPECT_FALSE(fields.first().toObject().value("required").toBool());
    EXPECT_EQ(fields.first().toObject().value("defaultLabel").toString(), "Alex");
    EXPECT_EQ(fields.at(2).toObject().value("kind").toString(), "date");
    EXPECT_EQ(fields.at(3).toObject().value("kind").toString(), "date");
    EXPECT_TRUE(fields.last().toObject().value("kind").toString().isEmpty());
    QJsonObject data{{"reporter", "max"}, {"assignee", "qa"}, {"customfield_17582", "2027-01-12"}, {"duedate", "2027-01-19"}};
    QJsonObject payload;
    ASSERT_TRUE(form::fillFields(payload, fields, data, server));
    const auto id = server ? QStringLiteral("name") : QStringLiteral("accountId");
    EXPECT_EQ(payload.value("reporter").toObject().value(id).toString(), "max");
    EXPECT_EQ(payload.value("assignee").toObject().value(id).toString(), "qa");
    EXPECT_EQ(payload.value("duedate").toString(), "2027-01-19");
    EXPECT_EQ(payload.value("customfield_17582").toString(), "2027-01-12");
    EXPECT_FALSE(payload.contains("customfield_12"));
    data.insert("customfield_12", "1");
    EXPECT_FALSE(form::fillFields(payload, fields, data, server));
    data.remove("customfield_12");
    data.insert("customfield_17582", "2027-02-29");
    EXPECT_FALSE(form::fillFields(payload, fields, data, server));
  }
}

TEST_F(JiraEditNetwork, IssueFieldsReadThroughUsesInstanceLabelsAndDoesNotPolluteOrdinaryLookups) {
  FakeHttpServer server;
  const QByteArray get = "GET /rest/api/2/issue/PAY-21";
  server.route(get,
               {200,
                R"({"key":"PAY-21","fields":{"project":{"key":"PAY"},"summary":"Review","reporter":{"displayName":"Alex"},
    "customfield_90005":"2027-01-12","customfield_90006":null,"customfield_90007":{"value":"Client","child":{"value":"Web"}},
    "labels":["ui","auth"],"description":{"type":"doc","version":1,"content":[{"type":"paragraph","content":[{"type":"text","text":"Flow"}]}]}},
    "names":{"customfield_90005":"Target start","customfield_90006":"Build team","reporter":"Reporter"},"schema":{"customfield_90005":{"type":"date"}}})",
                {}});
  JiraProvider provider;
  provider.setConfig(server.base(), {}, QStringLiteral("pat"), {});
  provider.setDeployment(JiraDeployment::Server);
  for(const bool preview : {true, false}) {
    bool finished = false;
    QString error;
    heap::integrations::ExternalTask result;
    provider.lookupTicket({{"lookup", "PAY-21"}, {"project", "PAY"}, {"preview", preview}},
                          [&](const heap::integrations::ExternalTask& issue, const QString&, const QString& failure) {
                            result = issue;
                            error = failure;
                            finished = true;
                          });
    ASSERT_TRUE(heap::testing::waitFor(finished));
    ASSERT_TRUE(error.isEmpty()) << error.toStdString();
    EXPECT_EQ(server.lastRequest(get).query.contains("fields=*all"), preview);
    EXPECT_EQ(server.lastRequest(get).query.contains("expand=names,schema"), preview);
    EXPECT_EQ(result.details.contains("jiraFields"), preview);
    if(!preview) {
      continue;
    }
    QJsonObject fields;
    for(const auto& value : result.details.value("jiraFields").toArray()) {
      fields.insert(value.toObject().value("key").toString(), value);
    }
    EXPECT_EQ(fields.size(), 8);
    EXPECT_EQ(fields.value("reporter").toObject().value("value").toString(), "Alex");
    EXPECT_EQ(fields.value("customfield_90005").toObject().value("label").toString(), "Target start");
    EXPECT_EQ(fields.value("customfield_90005").toObject().value("kind").toString(), "date");
    EXPECT_TRUE(fields.value("customfield_90006").toObject().value("value").toString().isEmpty());
    EXPECT_EQ(fields.value("customfield_90007").toObject().value("value").toString(), QStringLiteral("Client → Web"));
    EXPECT_EQ(fields.value("labels").toObject().value("value").toString(), "ui, auth");
    EXPECT_EQ(fields.value("description").toObject().value("value").toString().trimmed(), "Flow");
  }
  EXPECT_EQ(server.seen().size(), 2);
}

TEST(JiraTicketFields, CorporateFieldsKeepApiTypesAndRejectStaleIdsOrLocalTimes) {
  namespace form = heap::integrations::tickets;
  const auto metadata = QJsonDocument::fromJson(R"({
    "customfield_10":{"name":"Outcome","required":true,"schema":{"type":"string","custom":"acme:textarea"}},
    "customfield_11":{"name":"Release","required":true,"schema":{"type":"datetime"}},
    "customfield_12":{"name":"Reviewers","required":true,"schema":{"type":"array","items":"user"}},
    "customfield_13":{"name":"Region","required":true,"schema":{"type":"option-with-child"},
      "allowedValues":[{"id":"100","value":"EMEA","children":[{"id":"120","value":"EU"},{"id":"130","value":"UK","disabled":true}]}]},
    "assignee":{"required":true,"schema":{"type":"user"},
      "allowedValues":[{"accountId":"A","name":"ann","displayName":"Ann"},{"accountId":"B","name":"bob","active":false}]},
    "priority":{"schema":{"type":"priority"},"allowedValues":[{"id":"1","name":"Highest"}]}
  })")
                            .object();
  for(const bool server : {false, true}) {
    const auto fields = form::fields(metadata, true, server);
    ASSERT_EQ(fields.size(), 6);
    auto values = QJsonDocument::fromJson(R"({
      "customfield_10":"QA notes","customfield_11":"2026-03-15T17:00:00+05:30",
      "customfield_12":"1,2","customfield_13":"100/120","priority":"1"
    })")
                      .object();
    const auto id = server ? QStringLiteral("ann") : QStringLiteral("A");
    const auto identity = server ? QStringLiteral("name") : QStringLiteral("accountId");
    values.insert(QStringLiteral("assignee"), id);
    QJsonObject payload;
    ASSERT_TRUE(form::fillFields(payload, fields, values, server));
    EXPECT_EQ(payload.value(QStringLiteral("assignee")).toObject().value(identity).toString(), id);
    EXPECT_EQ(payload.value(QStringLiteral("customfield_10")).isObject(), !server);
    EXPECT_EQ(form::text(payload, "customfield_11"), QStringLiteral("2026-03-15T17:00:00.000+0530"));
    EXPECT_EQ(payload.value(QStringLiteral("customfield_12")).toArray().last().toObject().value(identity).toString(), QStringLiteral("2"));
    EXPECT_EQ(form::text(payload.value(QStringLiteral("customfield_13")).toObject().value(QStringLiteral("child")).toObject(), "id"),
              QStringLiteral("120"));
    EXPECT_EQ(form::text(payload.value(QStringLiteral("priority")).toObject(), "id"), QStringLiteral("1"));
    const auto refused = [&](const QString& name, const QString& bad) {
      auto input = values;
      input.insert(name, bad);
      QJsonObject output;
      EXPECT_FALSE(form::fillFields(output, fields, input, server));
    };
    refused(QStringLiteral("assignee"), server ? QStringLiteral("bob") : QStringLiteral("B"));
    refused(QStringLiteral("customfield_13"), QStringLiteral("100/130"));
    refused(QStringLiteral("customfield_12"), QStringLiteral("a,a"));
    refused(QStringLiteral("customfield_11"), QStringLiteral("2026-03-15T17:00:00"));
  }
}

TEST_F(JiraEditNetwork, AccountSearchUsesTheExactIssueOrProjectAndApiIdentity) {
  for(const auto deployment : {JiraDeployment::Server, JiraDeployment::Cloud}) {
    const bool dc = deployment == JiraDeployment::Server;
    FakeHttpServer server;
    const auto api = dc ? QByteArrayLiteral("GET /rest/api/2") : QByteArrayLiteral("GET /rest/api/3");
    const auto assignable = api + "/user/assignable/search";
    const auto general = api + "/user/search";
    const auto data =
        QByteArrayLiteral(R"([{"accountId":"A","name":"ann","displayName":"Ann"},{"accountId":"OLD","name":"disabled","active":false}])");
    server.route(assignable, {200, data, {}});
    server.route(general, {200, data, {}});
    JiraProvider provider;
    provider.setConfig(server.base(), dc ? QString() : QStringLiteral("me@example.com"), QStringLiteral("tok"), {});
    provider.setDeployment(deployment);
    const auto lookup = [&](const QString& project, const QString& issue, bool assign) {
      bool finished = false;
      provider.searchTicketUsers(project, issue, assign, QStringLiteral("Ann+qa"), [&](const QVariantList& list, const QString& error) {
        finished = true;
        EXPECT_TRUE(error.isEmpty()) << error.toStdString();
        ASSERT_EQ(list.size(), 1);
        EXPECT_EQ(list.first().toMap().value(QStringLiteral("id")).toString(), dc ? QStringLiteral("ann") : QStringLiteral("A"));
      });
      ASSERT_TRUE(heap::testing::waitFor(finished));
    };
    lookup(QStringLiteral("HT"), {}, true);
    const auto projectQuery = server.lastRequest(assignable).query;
    EXPECT_TRUE(projectQuery.contains("project=HT"));
    EXPECT_FALSE(projectQuery.contains("issueKey="));
    EXPECT_TRUE(projectQuery.contains(dc ? "username=Ann%2Bqa" : "query=Ann%2Bqa")) << projectQuery.toStdString();
    lookup({}, QStringLiteral("HT-7"), true);
    const auto issueQuery = server.lastRequest(assignable).query;
    EXPECT_TRUE(issueQuery.contains("issueKey=HT-7"));
    EXPECT_FALSE(issueQuery.contains("project="));
    lookup(QStringLiteral("HT"), {}, false);
    EXPECT_EQ(server.seen().count(general), 1);
    EXPECT_FALSE(server.lastRequest(general).query.contains("project="));
    EXPECT_EQ(server.seen().size(), 3);
  }
}

TEST_F(JiraEditNetwork, ServerSubtaskRequiresAnAvailableParentRequiredFieldsAndVerifiedKey) {
  FakeHttpServer server;
  const QByteArray meta = "GET /rest/api/2/issue/createmeta/DC/issuetypes";
  server.route(meta, {200, R"({"values":[{"id":"7","name":"Subtask","subtask":true}],"total":1})", {}});
  server.route(
      meta + "/7",
      {200,
       R"({"values":[{"fieldId":"summary","required":true},{"fieldId":"customfield_2","name":"Tier","required":true,"allowedValues":[{"id":"1","value":"First"}],"schema":{"type":"option"}}],"total":2})",
       {}});
  server.route(
      "GET /rest/api/2/issue/DC-1",
      {200, R"({"key":"DC-1","id":"10001","fields":{"project":{"key":"DC"},"summary":"Parent","issuetype":{"subtask":false}}})", {}});
  server.route("POST /rest/api/2/issue", {201, R"({"key":"DC-8","id":"10008"})", {}});
  server.route("GET /rest/api/2/issue/DC-8",
               {200, R"({"key":"DC-8","fields":{"project":{"key":"DC"},"summary":"New issue","parent":{"key":"DC-1"}}})", {}});
  JiraProvider p;
  p.setConfig(server.base(), {}, QStringLiteral("pat"), {});
  p.setDeployment(JiraDeployment::Server);
  QJsonObject input = QJsonDocument::fromJson(R"({"project":"DC","type":"7","title":"New issue","parent":"DC-1"})").object();
  QString error;
  QJsonObject form;
  bool finished = false;
  const auto load = [&] {
    finished = false;
    p.ticketForm(input, [&](const QJsonObject& value, const QString& failure) {
      form = value;
      error = failure;
      finished = true;
    });
    ASSERT_TRUE(heap::testing::waitFor(finished));
  };
  load();
  EXPECT_FALSE(error.isEmpty());
  EXPECT_TRUE(server.seen().isEmpty());
  p.setIssueCreationEnabled(true);
  input.insert(QStringLiteral("parent"), QStringLiteral("OTHER-2"));
  load();
  EXPECT_FALSE(error.isEmpty());
  input.insert(QStringLiteral("parent"), QStringLiteral("DC-1"));
  load();
  ASSERT_TRUE(error.isEmpty()) << error.toStdString();
  EXPECT_EQ(form.value(QStringLiteral("parentTitle")).toString(), QStringLiteral("Parent"));
  input.insert(QStringLiteral("stamp"), form.value(QStringLiteral("stamp")));
  heap::integrations::ExternalTask created;
  const auto send = [&](bool revoke) {
    finished = false;
    int calls = 0;
    p.createTicket(
        input,
        [&] {
          return !revoke || ++calls == 1;
        },
        [&](const heap::integrations::ExternalTask& issue, const QString&, const QString& e) {
          created = issue;
          error = e;
          finished = true;
        });
    ASSERT_TRUE(heap::testing::waitFor(finished));
  };
  send(false);
  EXPECT_FALSE(error.isEmpty()) << "missing required field";
  input.insert(QStringLiteral("values"), QJsonObject{{QStringLiteral("customfield_2"), QStringLiteral("1")}});
  send(true);
  EXPECT_FALSE(error.isEmpty());
  EXPECT_EQ(server.seen().count("POST /rest/api/2/issue"), 0);
  send(false);
  EXPECT_TRUE(error.isEmpty()) << error.toStdString();
  EXPECT_EQ(created.externalId, QStringLiteral("DC-8"));
  EXPECT_EQ(server.seen().count("POST /rest/api/2/issue"), 1);
  const auto payload =
      QJsonDocument::fromJson(server.lastRequest("POST /rest/api/2/issue").body).object().value(QStringLiteral("fields")).toObject();
  EXPECT_EQ(payload.value(QStringLiteral("parent")).toObject().value(QStringLiteral("id")).toString(), QStringLiteral("10001"));
  EXPECT_EQ(payload.value(QStringLiteral("customfield_2")).toObject().value(QStringLiteral("id")).toString(), QStringLiteral("1"));
}

TEST_F(JiraEditNetwork, EpicChildUsesServerFieldOrCloudParentAndReadsBackTheRelationship) {
  for(const bool serverMode : {true, false}) {
    SCOPED_TRACE(serverMode);
    FakeHttpServer server;
    const QByteArray api = serverMode ? "/rest/api/2" : "/rest/api/3";
    const auto get = "GET " + api + "/issue/";
    const auto meta = get + "createmeta/DC/issuetypes";
    const auto post = "POST " + api + "/issue";
    server.route(meta,
                 {200, R"({"values":[{"id":"7","name":"Subtask","subtask":true},{"id":"6","name":"Epic"},{"id":"9","name":"Task"}]})", {}});
    const QByteArray field =
        serverMode
            ? R"({"fieldId":"customfield_17981","name":"Programme","required":true,"schema":{"custom":"com.pyxis.greenhopper.jira:gh-epic-link","type":"any"}})"
            : R"({"key":"parent","required":false})";
    server.route(meta + "/9", {200, R"({"values":[{"fieldId":"summary"},)" + field + "]}", {}});
    server.route(
        get + "ROAD-15",
        {200,
         R"({"key":"ROAD-15","id":"1015","fields":{"project":{"key":"ROAD"},"summary":"Team release","issuetype":{"name":"Epic","subtask":false}}})",
         {}});
    server.route(post, {201, R"({"key":"DC-8","id":"10008"})", {}});
    const QByteArray link =
        serverMode ? R"("customfield_17981":"ROAD-15")" : R"("parent":{"key":"ROAD-15","fields":{"issuetype":{"name":"Epic"}}})";
    server.route(get + "DC-8", {200, R"({"key":"DC-8","fields":{"project":{"key":"DC"},"summary":"New issue",)" + link + "}}", {}});
    JiraProvider provider;
    provider.setConfig(server.base(), serverMode ? QString{} : QStringLiteral("dev@example.test"), QStringLiteral("pat"), {});
    provider.setDeployment(serverMode ? JiraDeployment::Server : JiraDeployment::Cloud);
    provider.setIssueCreationEnabled(true);
    QJsonObject input = QJsonDocument::fromJson(R"({"project":"DC","relation":"epic","parent":"ROAD-15","title":"New issue"})").object();
    bool finished = false;
    QString error;
    QJsonObject form;
    provider.ticketForm(input, [&](const QJsonObject& value, const QString& failure) {
      form = value;
      error = failure;
      finished = true;
    });
    ASSERT_TRUE(heap::testing::waitFor(finished));
    ASSERT_TRUE(error.isEmpty()) << error.toStdString();
    EXPECT_EQ(form.value(QStringLiteral("parentTitle")).toString(), QStringLiteral("Team release"));
    EXPECT_EQ(form.value(QStringLiteral("types")).toArray().size(), 1);
    EXPECT_TRUE(form.value(QStringLiteral("fields")).toArray().isEmpty());
    EXPECT_FALSE(server.seen().contains(post));
    input.insert(QStringLiteral("type"), form.value(QStringLiteral("type")));
    input.insert(QStringLiteral("stamp"), form.value(QStringLiteral("stamp")));
    finished = false;
    heap::integrations::ExternalTask created;
    provider.createTicket(
        input,
        [] {
          return true;
        },
        [&](const heap::integrations::ExternalTask& issue, const QString&, const QString& failure) {
          created = issue;
          error = failure;
          finished = true;
        });
    ASSERT_TRUE(heap::testing::waitFor(finished));
    ASSERT_TRUE(error.isEmpty()) << error.toStdString();
    EXPECT_EQ(server.seen().count(post), 1);
    const auto fields = QJsonDocument::fromJson(server.lastRequest(post).body).object().value(QStringLiteral("fields")).toObject();
    EXPECT_EQ(fields.value(QStringLiteral("issuetype")).toObject().value(QStringLiteral("id")).toString(), QStringLiteral("9"));
    EXPECT_EQ(fields.contains(QStringLiteral("parent")), !serverMode);
    EXPECT_EQ(fields.contains(QStringLiteral("customfield_17981")), serverMode);
    if(serverMode) {
      EXPECT_EQ(fields.value(QStringLiteral("customfield_17981")).toString(), QStringLiteral("ROAD-15"));
    } else {
      EXPECT_EQ(fields.value(QStringLiteral("parent")).toObject().value(QStringLiteral("id")).toString(), QStringLiteral("1015"));
    }
    EXPECT_EQ(created.details.value(QStringLiteral("parent")).toObject().value(QStringLiteral("key")).toString(),
              QStringLiteral("ROAD-15"));
  }
}

TEST_F(JiraEditNetwork, NeverCreatesAnUnparentedFallbackWhenEpicLinkIsUnavailable) {
  const auto field = heap::integrations::parseJiraEpicLinkField(
      R"([{"id":"customfield_3","name":"Epic Link"},{"id":"customfield_8","name":"Programme","schema":{"custom":"com.pyxis.greenhopper.jira:gh-epic-link"}}])");
  EXPECT_EQ(field, QStringLiteral("customfield_8"));
  const auto parsed = heap::integrations::parseJiraIssues(
      R"({"issues":[{"key":"DC-16","fields":{"project":{"key":"DC"},"summary":"Build","customfield_8":"ROAD-15"}},
                      {"key":"DC-17","fields":{"project":{"key":"DC"},"summary":"Tests","customfield_8":"ROAD-15","parent":{"key":"DC-16"}}}]})",
      QStringLiteral("https://issues.example.test/jira"),
      {},
      {},
      {},
      field);
  ASSERT_EQ(parsed.size(), 2);
  const auto parent = parsed.at(0).details.value(QStringLiteral("parent")).toObject();
  EXPECT_EQ(parent.value(QStringLiteral("key")).toString(), QStringLiteral("ROAD-15"));
  EXPECT_EQ(parent.value(QStringLiteral("url")).toString(), QStringLiteral("https://issues.example.test/jira/browse/ROAD-15"));
  EXPECT_EQ(parsed.at(1).details.value(QStringLiteral("parent")).toObject().value(QStringLiteral("key")).toString(),
            QStringLiteral("DC-16"));
  FakeHttpServer server;
  const QByteArray meta = "GET /rest/api/2/issue/createmeta/DC/issuetypes";
  server.route(meta, {200, R"({"values":[{"id":"9","name":"Task"}]})", {}});
  server.route(
      meta + "/9",
      {200, R"({"values":[{"fieldId":"summary"},{"fieldId":"customfield_8","name":"Epic Link","schema":{"type":"string"}}]})", {}});
  JiraProvider provider;
  provider.setConfig(server.base(), {}, QStringLiteral("pat"), {});
  provider.setDeployment(JiraDeployment::Server);
  provider.setIssueCreationEnabled(true);
  auto input =
      QJsonDocument::fromJson(R"({"project":"DC","relation":"epic","parent":"ROAD-15","title":"New issue","stamp":"outdated"})").object();
  bool finished = false;
  provider.createTicket(
      input,
      [] {
        return true;
      },
      [&](const heap::integrations::ExternalTask&, const QString&, const QString& failure) {
        EXPECT_EQ(failure, QStringLiteral("ticketForm.noEpicField"));
        finished = true;
      });
  ASSERT_TRUE(heap::testing::waitFor(finished));
  EXPECT_FALSE(server.seen().contains("POST /rest/api/2/issue"));
}

TEST_F(JiraEditNetwork, CloudCreateDoesNotRetryAnUnconfirmedWrite) {
  FakeHttpServer server;
  const QByteArray meta = "GET /rest/api/3/issue/createmeta/HT/issuetypes";
  server.route(meta, {200, R"({"issueTypes":[{"id":"9","name":"Task"}],"total":1})", {}});
  server.route(meta + "/9", {200, R"({"fields":[{"key":"summary","required":true},{"key":"description"}],"total":2})", {}});
  server.route("POST /rest/api/3/issue", {503, "{}", {}});
  JiraProvider p;
  p.setConfig(server.base(), QStringLiteral("me@example.com"), QStringLiteral("tok"), {});
  p.setDeployment(JiraDeployment::Cloud);
  p.setIssueCreationEnabled(true);
  QJsonObject input = QJsonDocument::fromJson(R"({"project":"HT","type":"9","title":"New issue","body":"Description"})").object();
  bool finished = false;
  p.ticketForm(input, [&](const QJsonObject& form, const QString& error) {
    EXPECT_TRUE(error.isEmpty());
    input.insert(QStringLiteral("stamp"), form.value(QStringLiteral("stamp")));
    p.createTicket(
        input,
        [] {
          return true;
        },
        [&](const heap::integrations::ExternalTask&, const QString&, const QString& e) {
          EXPECT_EQ(e, QStringLiteral("ticketForm.unknown"));
          finished = true;
        });
  });
  ASSERT_TRUE(heap::testing::waitFor(finished));
  EXPECT_EQ(server.seen().count("POST /rest/api/3/issue"), 1);
  const auto fields =
      QJsonDocument::fromJson(server.lastRequest("POST /rest/api/3/issue").body).object().value(QStringLiteral("fields")).toObject();
  EXPECT_EQ(fields.value(QStringLiteral("description")).toObject().value(QStringLiteral("type")).toString(), QStringLiteral("doc"));
}

TEST_F(JiraEditNetwork, SameNamedTransitionsUseTheSelectedWorkflowAndRequiredResolution) {
  FakeHttpServer server;
  const QByteArray path = "GET /rest/api/3/issue/HT-5";
  const QByteArray post = "POST /rest/api/3/issue/HT-5/transitions";
  const QByteArray open = R"({"key":"HT-5","fields":{"status":{"name":"To Do","id":"11"}}})";
  const QByteArray closed = R"({"key":"HT-5","fields":{"status":{"name":"Done","id":"27"}}})";
  server.routeSequence(path, {{200, open, {}}, {200, open, {}}, {200, closed, {}}});
  server.route(path + "/transitions",
               {200,
                R"({"transitions":[
       {"id":"21","name":"Skip","to":{"name":"Done","id":"27"}},
       {"id":"23","name":"Complete","to":{"name":"Done","id":"27"},"fields":{"resolution":{"name":"Resolution","required":true,"allowedValues":[{"id":"7","name":"Fixed"}]}}}
  ]})",
                {}});
  server.route(post, {204, "", {}});
  JiraProvider provider;
  provider.setConfig(server.base(), QStringLiteral("me@example.com"), QStringLiteral("tok"), {});
  provider.setDeployment(JiraDeployment::Cloud);
  QJsonObject request;
  QString error;
  bool finished = false;
  const auto done = [&](const QJsonObject& form, const QString& failure) {
    if(form.contains(QStringLiteral("stamp"))) {
      request = form;
    }
    error = failure;
    finished = true;
  };
  provider.transitionForm(QStringLiteral("HT-5"), QStringLiteral("done"), done);
  ASSERT_TRUE(heap::testing::waitFor(finished));
  EXPECT_EQ(request.value(QStringLiteral("choices")).toArray().size(), 2);
  EXPECT_TRUE(server.lastRequest(path + "/transitions").query.contains("expand=transitions.fields"));
  request.insert(QStringLiteral("from"), QStringLiteral("To Do"));
  request.insert(QStringLiteral("id"), QStringLiteral("23"));
  finished = false;
  provider.submitTransition(
      request,
      [] {
        return true;
      },
      done);
  ASSERT_TRUE(heap::testing::waitFor(finished));
  EXPECT_FALSE(error.isEmpty());
  EXPECT_EQ(server.seen().count(post), 0);
  request.insert(QStringLiteral("values"), QJsonObject{{QStringLiteral("resolution"), QStringLiteral("7")}});
  finished = false;
  provider.submitTransition(
      request,
      [] {
        return true;
      },
      done);
  ASSERT_TRUE(heap::testing::waitFor(finished));
  EXPECT_TRUE(error.isEmpty()) << error.toStdString();
  EXPECT_EQ(server.seen().count(post), 1);
  const auto payload = QJsonDocument::fromJson(server.lastRequest(post).body).object();
  EXPECT_EQ(payload.value(QStringLiteral("transition")).toObject().value(QStringLiteral("id")).toString(), QStringLiteral("23"));
  EXPECT_EQ(payload.value(QStringLiteral("fields"))
                .toObject()
                .value(QStringLiteral("resolution"))
                .toObject()
                .value(QStringLiteral("id"))
                .toString(),
            QStringLiteral("7"));
  finished = false;
  provider.submitTransition(
      request,
      [] {
        return true;
      },
      done);
  ASSERT_TRUE(heap::testing::waitFor(finished));
  EXPECT_FALSE(error.isEmpty()) << "the status changed since confirmation";
  EXPECT_EQ(server.seen().count(post), 1);
}

TEST_F(JiraEditNetwork, CloudSummaryAndAssignee) {
  FakeHttpServer server;
  server.route(
      "GET /rest/api/3/issue/HT-5",
      {.status = 200, .body = R"({"key":"HT-5","fields":{"project":{"key":"HT"},"summary":"five","assignee":{"displayName":"Ann"}}})"});
  server.route("PUT /rest/api/3/issue/HT-5", {.status = 204, .body = ""});
  JiraProvider p;
  p.setConfig(server.base(), QStringLiteral("me@example.com"), QStringLiteral("tok"), QString());
  p.setDeployment(JiraDeployment::Cloud);

  ContentEdit e;
  e.externalId = QStringLiteral("HT-5");
  e.field = QStringLiteral("summary");
  e.base = QStringLiteral("five");
  e.value = QStringLiteral("six");
  ContentEditResult r = run(p, e);
  EXPECT_EQ(r.outcome, QStringLiteral("ok")) << r.error.toStdString();
  EXPECT_EQ(server.lastRequest("PUT /rest/api/3/issue/HT-5").body, QByteArray(R"({"fields":{"summary":"six"}})"));

  e.field = QStringLiteral("assignee");
  e.base = QStringLiteral("Ann");
  e.value = QStringLiteral("acc-2");
  r = run(p, e);
  EXPECT_EQ(r.outcome, QStringLiteral("ok"));
  EXPECT_EQ(server.lastRequest("PUT /rest/api/3/issue/HT-5").body, QByteArray(R"({"fields":{"assignee":{"accountId":"acc-2"}}})"));

  // Unassign.
  e.value.clear();
  r = run(p, e);
  EXPECT_EQ(server.lastRequest("PUT /rest/api/3/issue/HT-5").body, QByteArray(R"({"fields":{"assignee":null}})"));

  // Changed in Jira since: nothing written, Jira's value handed back.
  const int puts = static_cast<int>(server.seen().count("PUT /rest/api/3/issue/HT-5"));
  e.field = QStringLiteral("summary");
  e.base = QStringLiteral("four");
  r = run(p, e);
  EXPECT_EQ(r.outcome, QStringLiteral("conflict"));
  EXPECT_EQ(r.remote, QStringLiteral("five"));
  EXPECT_EQ(server.seen().count("PUT /rest/api/3/issue/HT-5"), puts);
}

TEST_F(JiraEditNetwork, ServerWikiDescriptionNameAssigneeChecklistField) {
  FakeHttpServer server;
  server.route(
      "GET /rest/api/2/field",
      {.status = 200,
       .body =
           R"([{"id":"customfield_10500","name":"Checklists","schema":{"type":"string","custom":"com.railsware.jira.smartchecklist:text"}}])"});
  server.route("POST /rest/api/2/search", {.status = 200, .body = R"({"issues":[]})"});
  server.route(
      "GET /rest/api/2/issue/DC-1",
      {.status = 200,
       .body =
           R"({"key":"DC-1","fields":{"project":{"key":"DC"},"summary":"s","description":"h2. Plan\n\nOld.","assignee":{"displayName":"Ann"},"customfield_10500":"# Do\n- one\nfree text\n- two"}})"});
  server.route("PUT /rest/api/2/issue/DC-1", {.status = 204, .body = ""});
  JiraProvider p;
  p.setConfig(server.base(), QString(), QStringLiteral("pat"), QString());
  p.setDeployment(JiraDeployment::Server);
  // A pull learns the site's checklist field.
  bool pulled = false;
  QObject::connect(&p, &heap::integrations::IntegrationProvider::tasksFetched, &p, [&]() {
    pulled = true;
  });
  p.pullTasks();
  ASSERT_TRUE(heap::testing::waitFor(pulled));

  ContentEdit e;
  e.externalId = QStringLiteral("DC-1");
  e.field = QStringLiteral("description");
  e.base = QStringLiteral("h2. Plan\n\nOld.");
  e.value = QStringLiteral("## Plan\n\nNew **one**.");
  ContentEditResult r = run(p, e);
  ASSERT_EQ(r.outcome, QStringLiteral("ok")) << r.error.toStdString() << " " << r.detail.toStdString();
  const auto put = server.lastRequest("PUT /rest/api/2/issue/DC-1");
  EXPECT_EQ(put.headers.value("authorization"), QByteArray("Bearer pat"));
  EXPECT_EQ(
      QJsonDocument::fromJson(put.body).object().value(QStringLiteral("fields")).toObject().value(QStringLiteral("description")).toString(),
      QStringLiteral("h2. Plan\n\nNew *one*."));
  EXPECT_EQ(r.remote, QStringLiteral("h2. Plan\n\nNew *one*."));
  EXPECT_FALSE(put.body.contains("properties")) << "Server/DC refuses unknown fields";

  e.field = QStringLiteral("assignee");
  e.base = QStringLiteral("Ann");
  e.value = QStringLiteral("bob");
  r = run(p, e);
  EXPECT_EQ(server.lastRequest("PUT /rest/api/2/issue/DC-1").body, QByteArray(R"({"fields":{"assignee":{"name":"bob"}}})"));

  e.field = QStringLiteral("checklist");
  e.checklistOp = QStringLiteral("state");
  e.index = 2;
  e.value = QStringLiteral("done");
  e.baseChecklist = sc::parse(QStringLiteral("# Do\n- one\nfree text\n- two"));
  r = run(p, e);
  ASSERT_EQ(r.outcome, QStringLiteral("ok")) << r.error.toStdString();
  EXPECT_EQ(QJsonDocument::fromJson(server.lastRequest("PUT /rest/api/2/issue/DC-1").body)
                .object()
                .value(QStringLiteral("fields"))
                .toObject()
                .value(QStringLiteral("customfield_10500"))
                .toString(),
            QStringLiteral("# Do\n- one\nfree text\n+ two"));
  EXPECT_EQ(r.remoteChecklist.size(), 3);
  // The read before it asked for the field, and no property (none on DC).
  EXPECT_TRUE(server.lastRequest("GET /rest/api/2/issue/DC-1").query.contains("customfield_10500"));
}

class JiraSummaryWrite : public JiraEditNetwork {
 protected:
  void SetUp() override {
    JiraEditNetwork::SetUp();
    provider.setConfig(server.base(), "me@example.invalid", "synthetic", {});
    provider.setDeployment(JiraDeployment::Cloud);
    edit.externalId = "HT-5";
    edit.project = "HT";
    edit.field = "summary";
    edit.base = "five";
    edit.value = "six";
    server.route(get, {.status = 200, .body = R"({"key":"HT-5","fields":{"project":{"key":"HT"},"summary":"five"}})"});
  }

  FakeHttpServer server;
  JiraProvider provider;
  ContentEdit edit;
  const QByteArray get = "GET /rest/api/3/issue/HT-5";
  const QByteArray put = "PUT /rest/api/3/issue/HT-5";
};

TEST_F(JiraSummaryWrite, RejectsChangedIssueOrProjectBeforeWriting) {
  server.route(get, {.status = 200, .body = R"({"key":"HT-6","fields":{"project":{"key":"HT"},"summary":"five"}})"});
  EXPECT_EQ(run(provider, edit).outcome, "error");
  server.route(get, {.status = 200, .body = R"({"key":"HT-5","fields":{"project":{"key":"OTHER"},"summary":"five"}})"});
  EXPECT_EQ(run(provider, edit).outcome, "error");
  EXPECT_EQ(server.seen().count(get), 2);
  EXPECT_EQ(server.seen().count(put), 0);
}

TEST_F(JiraSummaryWrite, RechecksWritePermissionAfterReadingTheIssue) {
  const auto accessRevoked = run(provider, edit, [this] {
    return !server.seen().contains(get);
  });
  EXPECT_EQ(server.seen().count(get), 1);
  EXPECT_EQ(accessRevoked.outcome, "error");
  EXPECT_EQ(accessRevoked.error, "ticketForm.changed");
  EXPECT_EQ(server.seen().count(put), 0);
}

TEST_F(JiraSummaryWrite, AnSsoLoginPageDoesNotConfirmAnEdit) {
  server.route(put, {.status = 200, .body = "<html>SSO</html>"});
  EXPECT_EQ(run(provider, edit).outcome, "error");
  EXPECT_EQ(server.seen().count(put), 1);
}

TEST_F(JiraEditNetwork, ReadFailureNothingWritten) {
  FakeHttpServer server;
  server.route("GET /rest/api/3/issue/HT-5", {.status = 503, .body = R"({"errorMessages":["down"]})", .headers = {{"Retry-After", "120"}}});
  JiraProvider p;
  p.setConfig(server.base(), QStringLiteral("me@example.com"), QStringLiteral("tok"), QString());
  p.setDeployment(JiraDeployment::Cloud);
  ContentEdit e;
  e.externalId = QStringLiteral("HT-5");
  e.field = QStringLiteral("summary");
  e.value = QStringLiteral("x");
  const ContentEditResult r = run(p, e);
  EXPECT_EQ(r.outcome, QStringLiteral("error"));
  EXPECT_EQ(r.httpStatus, 503);
  EXPECT_EQ(r.retryAfterSecs, 120);
  EXPECT_EQ(server.seen().count("PUT /rest/api/3/issue/HT-5"), 0);
}
