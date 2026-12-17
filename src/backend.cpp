#include "backend.h"

#include <QClipboard>
#include <QDate>
#include <QFile>
#include <QGuiApplication>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QNetworkReply>
#include <QNetworkRequest>
#include <QUrlQuery>
#include <algorithm>

namespace {
const QString kDefaultTargets = "IDR,EUR,GBP,JPY,CNY,SGD,MYR,AUD";

// Rounded for display, in the unit the rate is quoted in.
QString formatRate(double value) {
    if (!std::isfinite(value))
        return QStringLiteral("—");
    const int decimals = value >= 1000 ? 0 : value >= 100 ? 2 : value >= 0.01 ? 4 : 6;
    return QString::number(value, 'f', decimals);
}
} // namespace

Backend::Backend(const QUrl &apiBase, const QString &catalog, QObject *parent)
    : QObject(parent),
      m_apiBase(apiBase.isEmpty() ? QUrl("https://api.frankfurter.dev/v2") : apiBase) {
    m_targets = kDefaultTargets.split(',');
    connect(&m_network, &QNetworkAccessManager::finished, this, [this](QNetworkReply *reply) {
        reply->deleteLater();
        m_busy = false;
        emit busyChanged();
        if (reply->error() != QNetworkReply::NoError) {
            setStatus("offline", reply->errorString());
            return;
        }
        read(reply->readAll());
    });
    loadCatalog(catalog.isEmpty() ? QStringLiteral(":/currencies.json") : catalog);
}

void Backend::setBase(const QString &base) {
    if (base.isEmpty() || base == m_base)
        return;
    m_base = base;
    emit baseChanged();
    fetch();
}

void Backend::setRangeDays(int days) {
    days = std::clamp(days, 1, 3650);
    if (days == m_rangeDays)
        return;
    m_rangeDays = days;
    emit rangeChanged();
    fetch();
}

void Backend::setStatus(const QString &code, const QString &detail) {
    if (code == m_statusCode && detail == m_statusDetail)
        return;
    m_statusCode = code;
    m_statusDetail = detail;
    emit statusChanged();
}

QString Backend::nameOf(const QString &code) const {
    return m_names.value(code, code);
}

void Backend::loadCatalog(const QString &path) {
    QFile file(path);
    if (!file.open(QIODevice::ReadOnly)) {
        setStatus("catalog-missing");
        return;
    }
    const QJsonArray all = QJsonDocument::fromJson(file.readAll()).array();
    QVariantList currencies;
    for (const QJsonValue &entry : all) {
        const QJsonObject object = entry.toObject();
        if (object.value("type").toString() != QLatin1String("currency"))
            continue;
        const QString code = object.value("iso_code").toString();
        const QString name = object.value("name").toString();
        if (code.isEmpty() || name.isEmpty())
            continue;
        m_names.insert(code, name);
        currencies.append(QVariantMap{{"code", code}, {"name", name}});
    }
    m_currencies = currencies;
    emit currenciesChanged();
}

void Backend::refresh() {
    fetch();
}

void Backend::fetch() {
    if (m_busy)
        return;
    QStringList quotes;
    for (const QString &code : m_targets)
        if (code != m_base)
            quotes << code;
    if (quotes.isEmpty()) {
        m_rows.clear();
        emit rowsChanged();
        return;
    }

    QUrl url(m_apiBase);
    url.setPath(url.path() + "/rates");
    QUrlQuery query;
    query.addQueryItem("base", m_base);
    query.addQueryItem("from", QDate::currentDate().addDays(-m_rangeDays).toString(Qt::ISODate));
    query.addQueryItem("quotes", quotes.join(','));
    url.setQuery(query);

    m_busy = true;
    emit busyChanged();
    setStatus("fetching");
    m_network.get(QNetworkRequest(url));
}

void Backend::read(const QByteArray &body) {
    QJsonParseError error;
    const QJsonDocument document = QJsonDocument::fromJson(body, &error);
    if (error.error != QJsonParseError::NoError || !document.isArray()) {
        setStatus("malformed");
        return;
    }

    QHash<QString, QVariantList> series;
    for (const QJsonValue &entry : document.array()) {
        const QJsonObject object = entry.toObject();
        const QString quote = object.value("quote").toString();
        const double rate = object.value("rate").toDouble();
        if (quote.isEmpty() || !std::isfinite(rate) || rate <= 0)
            continue;
        series[quote].append(QVariantMap{{"date", object.value("date").toString()}, {"rate", rate}});
    }
    for (auto it = series.begin(); it != series.end(); ++it)
        std::sort(it->begin(), it->end(), [](const QVariant &a, const QVariant &b) {
            return a.toMap().value("date").toString() < b.toMap().value("date").toString();
        });
    m_series = series;
    m_loaded = true;
    m_updated = QTime::currentTime().toString("HH:mm:ss");
    rebuildRows();
    setStatus("live", QString::number(m_rows.size()));
}

void Backend::rebuildRows() {
    QVariantList rows;
    for (const QString &quote : m_targets) {
        const QVariantList points = m_series.value(quote);
        if (points.isEmpty())
            continue;
        const QVariantMap latest = points.constLast().toMap();
        const double rate = latest.value("rate").toDouble();
        double lo = rate, hi = rate;
        for (const QVariant &point : points) {
            const double value = point.toMap().value("rate").toDouble();
            lo = std::min(lo, value);
            hi = std::max(hi, value);
        }
        QVariant pct;
        if (points.size() > 1) {
            const double previous = points.at(points.size() - 2).toMap().value("rate").toDouble();
            if (previous > 0)
                pct = (rate / previous - 1) * 100;
        }
        rows.append(QVariantMap{
            {"quote", quote},
            {"name", nameOf(quote)},
            {"rate", rate},
            {"rateText", formatRate(rate)},
            {"date", latest.value("date")},
            {"pct", pct},
            {"change", pct.isValid() ? (pct.toDouble() > 0 ? "up" : pct.toDouble() < 0 ? "down" : "flat") : "flat"},
            {"points", points},
            {"lo", lo},
            {"hi", hi},
            {"range", formatRate(lo) + " – " + formatRate(hi)},
        });
    }
    m_rows = rows;
    emit rowsChanged();
}

void Backend::addTarget(const QString &code) {
    const QString upper = code.trimmed().toUpper();
    if (upper.size() != 3 || !m_names.contains(upper)) {
        setStatus("unknown-currency", upper.isEmpty() ? QStringLiteral("—") : upper);
        return;
    }
    if (m_targets.contains(upper) || upper == m_base) {
        setStatus("already-shown", upper);
        return;
    }
    m_targets << upper;
    emit targetsChanged();
    fetch();
}

void Backend::removeTarget(const QString &code) {
    if (!m_targets.removeOne(code))
        return;
    emit targetsChanged();
    m_series.remove(code);
    rebuildRows();
}

QString Backend::csv() const {
    QString out = "date,base,quote,rate\n";
    for (const QString &quote : m_targets) {
        const QVariantList points = m_series.value(quote);
        for (const QVariant &point : points) {
            const QVariantMap row = point.toMap();
            out += row.value("date").toString() + ',' + m_base + ',' + quote + ','
                 + QString::number(row.value("rate").toDouble(), 'f', 6) + '\n';
        }
    }
    return out;
}

void Backend::copyRate(int index) {
    if (index < 0 || index >= m_rows.size())
        return;
    const QVariantMap row = m_rows.at(index).toMap();
    const QString text = tr("1 %1 = %2 %3 (%4)")
                             .arg(m_base, row.value("rateText").toString(), row.value("quote").toString(),
                                  row.value("date").toString());
    QGuiApplication::clipboard()->setText(text);
    setStatus("copied", row.value("quote").toString());
}

void Backend::copyCsv() {
    if (!m_loaded)
        return;
    QGuiApplication::clipboard()->setText(csv());
    setStatus("copied-csv");
}
