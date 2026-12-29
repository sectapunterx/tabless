#pragma once

#include <QRegularExpression>
#include <QStringList>

namespace heap::query {

inline bool isDisjunction(const QString& word) {
  return word.compare(QStringLiteral("OR"), Qt::CaseInsensitive) == 0 || word.compare(QStringLiteral("ИЛИ"), Qt::CaseInsensitive) == 0 ||
         word == QStringLiteral("|");
}

inline bool isConjunction(const QString& word) {
  return word == QStringLiteral("AND") || word == QStringLiteral("И");
}

// The command line may pull simple shortcuts out of natural-language text.
// In a filter that would move words between branches, split quoted values
// or reinterpret part of a status as a date. Let TaskQuery read it intact.
inline bool requiresExpressionOrder(const QString& text) {
  if(text.contains(QLatin1Char('"')) || text.contains(QLatin1Char('(')) || text.contains(QLatin1Char(')'))) {
    return true;
  }
  static const QRegularExpression equality(QStringLiteral(R"((?:^|\s)-?(?:status|статус)\s*=)"), QRegularExpression::CaseInsensitiveOption);
  if(text.contains(QLatin1Char('=')) && equality.match(text).hasMatch()) {
    return true;
  }
  const auto words = text.simplified().split(QLatin1Char(' '), Qt::SkipEmptyParts);
  for(const auto& word : words) {
    if(isDisjunction(word) || isConjunction(word)) {
      return true;
    }
  }
  return false;
}

}  // namespace heap::query
