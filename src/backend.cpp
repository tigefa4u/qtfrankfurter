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
#include <QSettings>
#include <QSet>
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

// A request Frankfurter answers, tagged so one reply handler can tell the
// kinds apart: the rates, the history's coverage, the provider names, or one
// pair's sources.
QNetworkRequest request(const QUrl &url, const char *kind) {
    QNetworkRequest result(url);
    result.setAttribute(QNetworkRequest::User, QString::fromLatin1(kind));
    result.setTransferTimeout(15000);
    return result;
}

QString kindOf(QNetworkReply *reply) {
    return reply->request().attribute(QNetworkRequest::User).toString();
}

// Far enough back to cover any pair Frankfurter has; a range picker clamps to
// what /coverage reports for the base currency.
QDate earliestAllowed(const QString &iso) {
    const QDate date = QDate::fromString(iso, Qt::ISODate);
    return date.isValid() ? date : QDate(1999, 1, 1);
}
} // namespace

Backend::Backend(const QUrl &apiBase, const QString &catalog, const QString &settingsFile, QObject *parent)
    : QObject(parent),
      m_apiBase(apiBase.isEmpty() ? QUrl("https://api.frankfurter.dev/v2") : apiBase),
      m_settingsFile(settingsFile) {
    m_targets = kDefaultTargets.split(',');
    // What the user picked last time, before anything is fetched, so the first
    // request already asks for the right base and range.
    if (!m_settingsFile.isEmpty()) {
        QSettings settings(m_settingsFile, QSettings::IniFormat);
        m_base = settings.value("base", m_base).toString();
        m_rangeDays = settings.value("rangeDays", m_rangeDays).toInt();
        const QStringList saved = settings.value("targets").toStringList();
        if (!saved.isEmpty())
            m_targets = saved;
        for (const QString &key : settings.childKeys())
            m_preferences.insert(key, settings.value(key).toString());
    }
    connect(&m_network, &QNetworkAccessManager::finished, this, [this](QNetworkReply *reply) {
        reply->deleteLater();
        const QString kind = kindOf(reply);
        if (kind == QLatin1String("sources")) {
            if (m_sourcesReply == reply)
                m_sourcesReply = nullptr;
            emit sourcesChanged();
            if (reply->error() == QNetworkReply::NoError)
                readSources(reply->readAll());
            return;
        }
        // A sources request never holds up the table, so only the others
        // report the fetch as finished.
        m_busy = false;
        emit busyChanged();
        if (reply->error() != QNetworkReply::NoError) {
            setStatus("offline", reply->errorString());
            return;
        }
        const QByteArray body = reply->readAll();
        if (kind == QLatin1String("coverage"))
            readCoverage(body);
        else if (kind == QLatin1String("providers"))
            readProviders(body);
        else
            read(body);
    });
    loadCatalog(catalog.isEmpty() ? QStringLiteral(":/currencies.json") : catalog);
    // The range picker can't offer more history than the base currency has,
    // and the sources pane names the banks, so both come from the API.
    fetchCoverage();
    fetchProviders();
}

void Backend::setBase(const QString &base) {
    if (base.isEmpty() || base == m_base)
        return;
    m_base = base;
    emit baseChanged();
    savePreference("base", base);
    // The pairs are quoted against the old base, so none of them survive, and
    // the coverage that bounds the range picker belongs to the old base too.
    m_series.clear();
    m_sources.clear();
    m_sourcesQuote.clear();
    emit sourcesChanged();
    rebuildRows();
    fetchCoverage();
    fetch();
}

void Backend::setRangeDays(int days) {
    days = std::clamp(days, 1, 3650);
    if (days == m_rangeDays)
        return;
    m_rangeDays = days;
    emit rangeChanged();
    savePreference("rangeDays", QString::number(days));
    fetch();
}

QString Backend::preference(const QString &key, const QString &fallback) const {
    return m_preferences.value(key, fallback);
}

void Backend::savePreference(const QString &key, const QString &value) {
    m_preferences.insert(key, value);
    if (m_settingsFile.isEmpty())
        return;
    QSettings settings(m_settingsFile, QSettings::IniFormat);
    settings.setValue(key, value);
}

void Backend::saveTargets() {
    savePreference("targets", m_targets.join(','));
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
        currencies.append(QVariantMap{
            {"code", code},
            {"name", name},
            {"symbol", object.value("symbol").toString()},
            {"start", object.value("start_date").toString()},
        });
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
    // The range the user picked, but never before the history the base
    // currency has: no request for years that would come back empty.
    QDate from = QDate::currentDate().addDays(-m_rangeDays);
    const QDate earliest = earliestAllowed(m_earliest);
    if (from < earliest)
        from = earliest;
    query.addQueryItem("from", from.toString(Qt::ISODate));
    query.addQueryItem("quotes", quotes.join(','));
    // Daily bars for a short range, one bar a month once there are too many to
    // draw: a five-year range is 60 points rather than 1300.
    if (m_rangeDays > 90)
        query.addQueryItem("group", "month");
    url.setQuery(query);

    m_busy = true;
    emit busyChanged();
    setStatus("fetching");
    m_network.get(request(url, "rates"));
}

void Backend::fetchCoverage() {
    QUrl url(m_apiBase);
    url.setPath(url.path() + "/coverage");
    QUrlQuery query;
    query.addQueryItem("base", m_base);
    url.setQuery(query);
    m_network.get(request(url, "coverage"));
}

void Backend::fetchProviders() {
    QUrl url(m_apiBase);
    url.setPath(url.path() + "/providers");
    m_network.get(request(url, "providers"));
}

void Backend::readCoverage(const QByteArray &body) {
    const QJsonObject object = QJsonDocument::fromJson(body).object();
    const QString start = object.value("start_date").toString();
    const QString end = object.value("end_date").toString();
    if (start == m_earliest && end == m_latest)
        return;
    m_earliest = start;
    m_latest = end;
    emit coverageChanged();
}

void Backend::readProviders(const QByteArray &body) {
    const QJsonArray all = QJsonDocument::fromJson(body).array();
    for (const QJsonValue &entry : all) {
        const QJsonObject object = entry.toObject();
        const QString key = object.value("key").toString();
        if (!key.isEmpty())
            m_providerNames.insert(key, object.value("name").toString());
    }
    // A sources pane opened before the names arrived learns them now.
    if (!m_sources.isEmpty()) {
        QVariantList sources = m_sources.value("list").toList();
        for (QVariant &entry : sources) {
            QVariantMap source = entry.toMap();
            source["name"] = m_providerNames.value(source.value("key").toString(),
                                                   source.value("key").toString());
            entry = source;
        }
        m_sources["list"] = sources;
        emit sourcesChanged();
    }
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
    saveTargets();
    fetch();
}

void Backend::removeTarget(const QString &code) {
    if (!m_targets.removeOne(code))
        return;
    emit targetsChanged();
    saveTargets();
    m_series.remove(code);
    if (m_sourcesQuote == code) {
        m_sources.clear();
        m_sourcesQuote.clear();
        emit sourcesChanged();
    }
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
    copyQuote(m_rows.at(index).toMap().value("quote").toString());
}

void Backend::copyQuote(const QString &quote) {
    for (const QVariant &entry : m_rows) {
        const QVariantMap row = entry.toMap();
        if (row.value("quote").toString() != quote)
            continue;
        const QString text = tr("1 %1 = %2 %3 (%4)")
                                 .arg(m_base, row.value("rateText").toString(), quote,
                                      row.value("date").toString());
        QGuiApplication::clipboard()->setText(text);
        setStatus("copied", quote);
        return;
    }
}

void Backend::copyCsv() {
    if (!m_loaded)
        return;
    QGuiApplication::clipboard()->setText(csv());
    setStatus("copied-csv");
}

void Backend::loadSources(const QString &quote) {
    if (quote.isEmpty() || quote == m_base)
        return;
    if (m_sourcesReply) {
        m_sourcesReply->abort();
        m_sourcesReply->deleteLater();
        m_sourcesReply = nullptr;
    }
    m_sourcesQuote = quote;
    m_sources = QVariantMap{{"quote", quote}};
    emit sourcesChanged();

    // One day, one pair, with the banks that reported it: the aggregated rate
    // hides that sources publish on different days, and the pane shows each
    // source's own date so a stale one can't pass for today's.
    QUrl url(m_apiBase);
    url.setPath(url.path() + "/rate/" + m_base + "/" + quote);
    QUrlQuery query;
    query.addQueryItem("expand", "providers");
    url.setQuery(query);
    m_sourcesReply = m_network.get(request(url, "sources"));
    emit sourcesChanged();
}

void Backend::readSources(const QByteArray &body) {
    const QJsonObject object = QJsonDocument::fromJson(body).object();
    if (object.value("quote").toString() != m_sourcesQuote && m_sourcesQuote.isEmpty())
        return;
    QVariantList list;
    QSet<QString> stale;
    const QString date = object.value("date").toString();
    for (const QJsonValue &entry : object.value("providers").toArray()) {
        const QJsonObject provider = entry.toObject();
        const QString key = provider.value("key").toString();
        const QString published = provider.value("date").toString();
        if (key.isEmpty())
            continue;
        if (!published.isEmpty() && published < date)
            stale.insert(key);
        list.append(QVariantMap{
            {"key", key},
            {"name", m_providerNames.value(key, key)},
            {"date", published},
            {"rate", provider.value("rate").toDouble()},
            {"rateText", formatRate(provider.value("rate").toDouble())},
            {"stale", !published.isEmpty() && published < date},
        });
    }
    std::sort(list.begin(), list.end(), [](const QVariant &a, const QVariant &b) {
        return a.toMap().value("name").toString() < b.toMap().value("name").toString();
    });
    m_sources = QVariantMap{
        {"quote", m_sourcesQuote},
        {"date", date},
        {"rate", object.value("rate").toDouble()},
        {"rateText", formatRate(object.value("rate").toDouble())},
        {"list", list},
        {"count", list.size()},
        {"staleCount", stale.size()},
    };
    emit sourcesChanged();
}
