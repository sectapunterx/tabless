#pragma once

#include "integrations/IntegrationProvider.h"
#include "integrations/IntegrationTypes.h"

#include <QByteArray>
#include <QHash>
#include <QString>
#include <QVector>

class QNetworkAccessManager;

namespace heap::integrations {

struct TrelloBoardLists {
  QHash<QString, QString> names;
  QHash<QString, QString> owners;
  QHash<QString, QString> boards;
  bool acrossBoards = false;
  bool valid = false;
};

TrelloBoardLists trelloBoardLists(const QByteArray& json, bool acrossBoards);

// Board membership scopes list labels. Missing names stay explicitly unknown.
QVector<ExternalTask> parseTrelloCards(const QByteArray& json, const TrelloBoardLists& context);

// Bespoke provider for Trello: auth is an API key + token in the query string,
// and a card's status lives in a separate "lists" resource, so it needs a second
// request the generic RestIssueProvider can't express. Pull-only for v1.
class TrelloProvider : public IntegrationProvider {
  Q_OBJECT

 public:
  explicit TrelloProvider(QObject* parent = nullptr);
  ~TrelloProvider() override;

  // `board` is optional: blank pulls the member's cards across all boards
  // and a board id scopes to it. In either case load the lists in one request.
  void setConfig(const QString& key, const QString& token, const QString& board);
  bool isConfigured() const;

  QString id() const override {
    return QStringLiteral("trello");
  }

  QString displayName() const override {
    return QStringLiteral("Trello");
  }

  void testConnection() override;
  void pullTasks() override;
  void pushStatusChange(const QString& externalId, const QString& newStatus, const QString& project) override;

 private:
  void fetchCards(const TrelloBoardLists& context);

  QNetworkAccessManager* m_nam = nullptr;
  QString m_key;
  QString m_token;
  QString m_board;
};

}  // namespace heap::integrations
