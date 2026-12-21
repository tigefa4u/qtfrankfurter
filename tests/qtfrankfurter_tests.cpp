#include <QClipboard>
#include <QDir>
#include <QGuiApplication>
#include <QTcpServer>
#include <QTcpSocket>
#include <QFile>
#include <QJsonDocument>
#include <QJsonObject>
#include <QLocalServer>
#include <QLocalSocket>
#include <QQmlApplicationEngine>
#include <QQmlContext>
#include <QQuickItem>
#include <QQuickWindow>
#include <QRegularExpression>
#include <QTemporaryDir>
#include <QtTest>

#include "backend.h"
#include "theme.h"
#include "translator.h"

namespace {

bool write(const QString &path, const QByteArray &contents) {
    QFile file(path);
    return file.open(QIODevice::WriteOnly) && file.write(contents) == contents.size();
}

int lines(const QString &path) {
    QFile file(path);
    return file.open(QIODevice::ReadOnly) ? file.readAll().count('\n') : 0;
}

struct EnvironmentGuard {
    QByteArray name;
    QByteArray old;
    bool wasSet = false;
    explicit EnvironmentGuard(const char *key) : name(key) {
        wasSet = qEnvironmentVariableIsSet(key);
        old = qgetenv(key);
    }
    ~EnvironmentGuard() {
        if (wasSet)
            qputenv(name.constData(), old);
        else
            qunsetenv(name.constData());
    }
    void set(const QByteArray &value) { qputenv(name.constData(), value); }
};

// The window's item with this objectName. What a Repeater, ListView or Loader
// makes isn't a QObject child of the window, so findChild never finds it; walk
// the items instead. Popups aren't items: find those with findChild.
QQuickItem *item(QQuickItem *from, const QString &name) {
    for (auto *child : from->childItems()) {
        if (child->objectName() == name)
            return child;
        if (auto *found = item(child, name))
            return found;
    }
    return nullptr;
}

// A hyprctl that answers with response.json beside it and counts its calls.
QString fakeHyprctl(const QString &directory) {
    const QString command = directory + "/hyprctl";
    write(command, "#!/bin/bash\necho >> '" + directory.toUtf8() + "/calls'\ncat '" + directory.toUtf8()
                       + "/response.json'\n");
    QFile::setPermissions(command, QFile::ReadOwner | QFile::WriteOwner | QFile::ExeOwner);
    return command;
}

// A local HTTP server the backend can be pointed at: each request is answered
// by whatever body the test last set.
// A local HTTP server the backend can be pointed at: each request path is
// answered by the longest route set for it, so /rates, /coverage, /providers,
// and /rate/{base}/{quote} can differ.
class RatesServer : public QObject {
public:
    explicit RatesServer(QObject *parent = nullptr) : QObject(parent) {
        connect(&m_server, &QTcpServer::newConnection, this, [this] {
            while (QTcpSocket *socket = m_server.nextPendingConnection()) {
                connect(socket, &QTcpSocket::readyRead, socket, [this, socket] {
                    const QString path = QString::fromUtf8(socket->readAll()).split(' ').value(1);
                    m_paths << path;
                    QByteArray body;
                    QString matched;
                    for (auto it = m_routes.begin(); it != m_routes.end(); ++it)
                        if (path.startsWith(it.key()) && it.key().size() > matched.size()) {
                            body = it.value();
                            matched = it.key();
                        }
                    const QByteArray response = "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: "
                                                + QByteArray::number(body.size()) + "\r\nConnection: close\r\n\r\n"
                                                + body;
                    socket->write(response);
                    socket->disconnectFromHost();
                });
            }
        });
        m_server.listen(QHostAddress::LocalHost, 0);
    }

    QUrl base() const { return QUrl(QString("http://127.0.0.1:%1").arg(m_server.serverPort())); }
    // The same body for every route, for the tests that only care about rates.
    void respond(const QByteArray &body) { m_routes.insert("/", body); }
    void route(const QString &prefix, const QByteArray &body) { m_routes.insert(prefix, body); }
    QStringList paths() const { return m_paths; }
    void clearPaths() { m_paths.clear(); }
    QString lastPathFor(const QString &prefix) const {
        for (int i = m_paths.size() - 1; i >= 0; --i)
            if (m_paths[i].startsWith(prefix))
                return m_paths[i];
        return {};
    }

private:
    QTcpServer m_server;
    QHash<QString, QByteArray> m_routes;
    QStringList m_paths;
};

// Two days of two pairs, as Frankfurter answers.
const QByteArray kRates = R"([
  {"date":"2026-12-16","base":"USD","quote":"EUR","rate":0.9},
  {"date":"2026-12-17","base":"USD","quote":"EUR","rate":0.95},
  {"date":"2026-12-16","base":"USD","quote":"IDR","rate":18000},
  {"date":"2026-12-17","base":"USD","quote":"IDR","rate":18400}
])";

QJsonObject readCatalog(const QString &path) {
    QFile file(path);
    return file.open(QIODevice::ReadOnly) ? QJsonDocument::fromJson(file.readAll()).object() : QJsonObject();
}

// The placeholders in a text, sorted: %1 to %99, and the count (%n, %Ln).
QStringList placeholders(const QString &text) {
    static const QRegularExpression placeholder("%L?(?:[1-9][0-9]?|n)");
    QStringList found;
    for (auto it = placeholder.globalMatch(text); it.hasNext();)
        found << it.next().captured();
    found.sort();
    return found;
}

// Every text the sources hand to qsTr() or tr(), and whether a call passes it
// a count. It walks the code a token at a time, so a string never hides a
// comment or the other way round, C++'s adjacent literals join, and QML's
// single quotes count. A text that isn't a literal can't be in a catalog.
QMap<QString, bool> translatables(const QString &folder, QStringList *problems) {
    QMap<QString, bool> found;
    for (const QFileInfo &info : QDir(folder).entryInfoList({"*.qml", "*.js", "*.cpp", "*.h"}, QDir::Files)) {
        QFile file(info.filePath());
        if (!file.open(QIODevice::ReadOnly))
            continue;
        const QString code = QString::fromUtf8(file.readAll());
        qsizetype i = 0;
        auto literal = [&](QString *text) {
            const QChar quote = code[i++];
            for (; i < code.size() && code[i] != quote; ++i) {
                if (code[i] == '\\' && i + 1 < code.size()) {
                    const QChar escaped = code[++i];
                    const int digits = escaped == 'u' ? 4 : escaped == 'x' ? 2 : 0;
                    bool hex = false;
                    const ushort unit = code.mid(i + 1, digits).toUShort(&hex, 16);
                    if (digits && hex) {
                        *text += QChar(unit);
                        i += digits;
                    } else {
                        *text += escaped == 'n' ? QChar('\n') : escaped == 't' ? QChar('\t') : escaped;
                    }
                } else {
                    *text += code[i];
                }
            }
            ++i;
        };
        auto skipSpace = [&] {
            while (i < code.size() && code[i].isSpace())
                ++i;
        };
        while (i < code.size()) {
            const QChar c = code[i];
            if (code.mid(i, 2) == "//") {
                i = code.indexOf('\n', i);
                if (i < 0)
                    break;
            } else if (code.mid(i, 2) == "/*") {
                i = code.indexOf("*/", i + 2);
                if (i < 0)
                    break;
                i += 2;
            } else if (c == '"' || c == '\'') {
                QString skipped;
                literal(&skipped);
            } else if (c.isLetter() || c == '_') {
                const qsizetype start = i;
                while (i < code.size() && (code[i].isLetterOrNumber() || code[i] == '_'))
                    ++i;
                const QString word = code.mid(start, i - start);
                skipSpace();
                if ((word != "qsTr" && word != "tr") || i >= code.size() || code[i] != '(')
                    continue;
                ++i;
                skipSpace();
                if (i >= code.size() || (code[i] != '"' && code[i] != '\'')) {
                    *problems << info.fileName() + ": not a literal: " + code.mid(start, 40);
                    continue;
                }
                QString text;
                do {
                    literal(&text);
                    skipSpace();
                } while (i < code.size() && code[i] == '"');
                // The arguments after the text, to the call's closing parenthesis.
                int depth = 0, commas = 0;
                while (i < code.size()) {
                    const QChar d = code[i];
                    if (d == '"' || d == '\'') {
                        QString skipped;
                        literal(&skipped);
                        continue;
                    }
                    if (d == '(' || d == '[' || d == '{')
                        ++depth;
                    else if ((d == ')' || d == ']' || d == '}') && depth-- == 0)
                        break;
                    else if (d == ',' && depth == 0)
                        ++commas;
                    ++i;
                }
                found[text] = found.value(text) || commas >= 2;
            } else {
                ++i;
            }
        }
    }
    return found;
}

} // namespace

class qtfrankfurterTests : public QObject {
    Q_OBJECT

private slots:
    void backendReadsTheRates() {
        // The server answers with what the test set, and the request asks for
        // the base and the quote list the app is watching.
        QTemporaryDir dir;
        RatesServer server;
        server.respond(kRates);
        Backend backend(server.base(), dir.path() + "/missing.json");
        const QStringList watched{"IDR", "EUR", "GBP", "JPY", "CNY", "SGD", "MYR", "AUD"};
        QCOMPARE(backend.targets(), watched);

        backend.refresh();
        QTRY_COMPARE(backend.rows().size(), 2);
        const QString path = server.lastPathFor("/rates?");
        QVERIFY(path.contains("base=USD"));
        QVERIFY(path.contains("quotes=IDR,EUR,GBP,JPY,CNY,SGD,MYR,AUD"));

        // Rows keep the order of the list the user watches, with the day's
        // change against the sample before it and a formatted rate.
        const QVariantMap idr = backend.rows().value(0).toMap();
        QCOMPARE(idr.value("quote").toString(), QString("IDR"));
        QCOMPARE(idr.value("rateText").toString(), QString("18400"));
        QCOMPARE(idr.value("range").toString(), QString("18000 – 18400"));
        QCOMPARE(idr.value("points").toList().size(), 2);
        QVERIFY(idr.value("pct").toDouble() > 2.2 && idr.value("pct").toDouble() < 2.3);
        QCOMPARE(idr.value("change").toString(), QString("up"));
        // No data for the other six, so they aren't rows.
        QCOMPARE(backend.rows().value(1).toMap().value("quote").toString(), QString("EUR"));
    }

    void backendReportsWhatItCannotRead() {
        QTemporaryDir dir;
        RatesServer server;
        server.respond("not json");
        Backend backend(server.base(), dir.path() + "/missing.json");
        // A catalog that can't be opened is said in the window, not hidden.
        QCOMPARE(backend.statusCode(), QString("catalog-missing"));
        backend.refresh();
        QTRY_COMPARE(backend.statusCode(), QString("malformed"));
        QVERIFY(backend.rows().isEmpty());
    }

    void backendAddsAndRemovesTargets() {
        QTemporaryDir dir;
        QVERIFY(write(dir.path() + "/currencies.json", R"([
            {"iso_code":"CHF","name":"Swiss Franc","type":"currency"},
            {"iso_code":"EUR","name":"Euro","type":"currency"},
            {"iso_code":"BTC","name":"Bitcoin","type":"crypto"}
        ])"));
        RatesServer server;
        server.respond(kRates);
        Backend backend(server.base(), dir.path() + "/currencies.json");
        QCOMPARE(backend.currencies().size(), 3);
        QCOMPARE(backend.nameOf("CHF"), QString("Swiss Franc"));
        QCOMPARE(backend.nameOf("BTC"), QString("Bitcoin"));

        backend.addTarget("chf");
        QVERIFY(backend.targets().contains("CHF"));
        // A code the catalog doesn't have, a pair already shown, and the base
        // itself are refused with a reason, never added silently.
        backend.addTarget("XXX");
        QCOMPARE(backend.statusCode(), QString("unknown-currency"));
        QCOMPARE(backend.statusDetail(), QString("XXX"));
        QVERIFY(!backend.targets().contains("XXX"));
        backend.addTarget("EUR");
        QCOMPARE(backend.statusCode(), QString("already-shown"));
        QCOMPARE(backend.statusDetail(), QString("EUR"));
        backend.addTarget("USD");
        QVERIFY(!backend.targets().contains("USD"));

        backend.removeTarget("CHF");
        QVERIFY(!backend.targets().contains("CHF"));
    }

    void backendAddsAssetsAndHistoricalCurrencies() {
        // Frankfurter's full catalogue includes crypto, metals, and historical
        // currencies, not only active three-letter currencies. Adding one must
        // accept its code, request its metadata, and carry its symbol into rows.
        QTemporaryDir dir;
        QVERIFY(write(dir.path() + "/currencies.json", R"JSON([
            {"iso_code":"AAVE","name":"Aave","type":"crypto"},
            {"iso_code":"DEM","name":"German Mark","type":"currency"},
            {"iso_code":"USD","name":"US Dollar","type":"currency"},
            {"iso_code":"XAU","name":"Gold (Troy Ounce)","type":"metal"}
        ])JSON"));
        RatesServer server;
        server.respond(R"JSON([
            {"date":"2026-12-16","base":"USD","quote":"AAVE","rate":0.0001},
            {"date":"2026-12-17","base":"USD","quote":"AAVE","rate":0.00011}
        ])JSON");
        server.route("/currency/AAVE", R"JSON({"iso_code":"AAVE","name":"Aave","symbol":"AAVE",
            "type":"crypto","start_date":"2020-10-10"})JSON");
        server.route("/currency/XAU", R"JSON({"iso_code":"XAU","name":"Gold (Troy Ounce)","symbol":"oz t",
            "type":"metal","start_date":"1968-04-01"})JSON");
        server.route("/currency/DEM", R"JSON({"iso_code":"DEM","name":"German Mark","symbol":"DM",
            "type":"currency","start_date":"1948-06-21"})JSON");

        Backend backend(server.base(), dir.path() + "/currencies.json");
        QCOMPARE(backend.currencies().size(), 4);
        QCOMPARE(backend.nameOf("AAVE"), QString("Aave"));

        backend.addTarget("aave");
        QVERIFY(backend.targets().contains("AAVE"));
        QTRY_COMPARE(backend.symbolOf("AAVE"), QString("AAVE"));
        QCOMPARE(backend.startOf("AAVE"), QString("2020-10-10"));
        QVERIFY(!server.lastPathFor("/currency/AAVE").isEmpty());
        QTRY_COMPARE(backend.rows().size(), 1);
        QCOMPARE(backend.rows().first().toMap().value("symbol").toString(), QString("AAVE"));

        // A newly chosen asset base also loads its metadata and is accepted by
        // the rates endpoint.
        server.clearPaths();
        backend.setBase("XAU");
        QTRY_VERIFY(server.lastPathFor("/rates?").contains("base=XAU"));
        QTRY_COMPARE(backend.symbolOf("XAU"), QString("oz t"));
        QVERIFY(!server.lastPathFor("/currency/XAU").isEmpty());

        backend.setBase("USD");
        QTRY_VERIFY(server.lastPathFor("/rates?").contains("base=USD"));
        backend.addTarget("XAU");
        QVERIFY(backend.targets().contains("XAU"));
        backend.addTarget("DEM");
        QVERIFY(backend.targets().contains("DEM"));
        QTRY_COMPARE(backend.symbolOf("DEM"), QString("DM"));
    }

    void backendRetriesCurrencyMetadataOnRefresh() {
        QTemporaryDir dir;
        QVERIFY(write(dir.path() + "/currencies.json", R"JSON([
            {"iso_code":"CHF","name":"Swiss Franc","type":"currency"},
            {"iso_code":"USD","name":"US Dollar","type":"currency"}
        ])JSON"));
        RatesServer server;
        server.route("/currency/CHF", "[]");
        server.respond(kRates);
        Backend backend(server.base(), dir.path() + "/currencies.json");
        backend.setBase("CHF");
        QTRY_VERIFY(!server.lastPathFor("/currency/CHF").isEmpty());

        server.route("/currency/CHF", R"JSON({"iso_code":"CHF","symbol":"Fr","start_date":"1948-06-21"})JSON");
        QTRY_VERIFY_WITH_TIMEOUT(([&] {
            backend.refresh();
            return backend.symbolOf("CHF") == QLatin1String("Fr");
        })(), 5000);
    }

    void bundledCatalogueCoversCurrenciesAndOtherAssets() {
        // The catalogue shipped in the binary matches /currencies?scope=all:
        // every active/historical currency plus metals and crypto assets.
        QTemporaryDir dir;
        RatesServer server;
        server.respond(kRates);
        Backend backend(server.base(), {}, dir.path() + "/missing.ini");
        QCOMPARE(backend.currencies().size(), 258);
        int currencies = 0, assets = 0;
        for (const QVariant &entry : backend.currencies()) {
            const QString type = entry.toMap().value("type").toString();
            if (type == QLatin1String("currency"))
                ++currencies;
            else if (type == QLatin1String("metal") || type == QLatin1String("crypto"))
                ++assets;
        }
        QCOMPARE(currencies, 219);
        QCOMPARE(assets, 39);
        QCOMPARE(backend.nameOf("DEM"), QString("German Mark"));
        QCOMPARE(backend.nameOf("XAU"), QString("Gold (Troy Ounce)"));
        QCOMPARE(backend.nameOf("AAVE"), QString("Aave"));
    }

    void backendCopiesItsRates() {
        QTemporaryDir dir;
        RatesServer server;
        server.respond(kRates);
        Backend backend(server.base(), dir.path() + "/missing.json");
        backend.refresh();
        QTRY_COMPARE(backend.rows().size(), 2);

        backend.copyRate(0);
        QCOMPARE(QGuiApplication::clipboard()->text(), QString("1 USD = 18400 IDR (2026-12-17)"));

        backend.copyCsv();
        const QStringList lines = QGuiApplication::clipboard()->text().split('\n');
        QCOMPARE(lines.value(0), QString("date,base,quote,rate"));
        QVERIFY(lines.contains("2026-12-17,USD,IDR,18400.000000"));
        QVERIFY(lines.contains("2026-12-16,USD,EUR,0.900000"));
    }

    void backendGroupsLongRangesByBarWidth() {
        // Past a quarter one bar a week keeps a year light, past a year one a
        // month keeps five years light; inside a quarter, every day is asked
        // for so a three-month trend stays truthful.
        QTemporaryDir dir;
        RatesServer server;
        server.respond(kRates);
        Backend backend(server.base(), dir.path() + "/missing.json");

        backend.refresh();
        QTRY_VERIFY(!server.lastPathFor("/rates?").isEmpty());
        QVERIFY(!server.lastPathFor("/rates?").contains("group="));

        server.clearPaths();
        backend.setRangeDays(365);
        QTRY_VERIFY(!server.lastPathFor("/rates?").isEmpty());
        QVERIFY(server.lastPathFor("/rates?").contains("group=week"));

        server.clearPaths();
        backend.setRangeDays(1825);
        QTRY_VERIFY(!server.lastPathFor("/rates?").isEmpty());
        QVERIFY(server.lastPathFor("/rates?").contains("group=month"));
    }

    void backendStartsAtTheCoveredHistory() {
        // The range picker can't offer history the base currency doesn't have,
        // so the request starts where /coverage says the data does, and the
        // window can read those bounds.
        QTemporaryDir dir;
        RatesServer server;
        server.route("/coverage", R"({"base":"BSD","quotes":null,"providers":null,
                                      "start_date":"2025-01-01","end_date":"2026-12-17"})");
        server.respond(kRates);
        Backend backend(server.base(), dir.path() + "/missing.json");
        QTRY_COMPARE(backend.earliest(), QString("2025-01-01"));
        QCOMPARE(backend.latest(), QString("2026-12-17"));

        // Ten years asked for, but the history starts in 2025, so the request
        // starts there rather than at a date that would come back empty.
        backend.setRangeDays(3650);
        QTRY_VERIFY(!server.lastPathFor("/rates?").isEmpty());
        QVERIFY(server.lastPathFor("/rates?").contains("from=2025-01-01"));

        // Inside the history there is nothing to clamp: a short range asks for
        // the days it means.
        const QDate from = QDate::currentDate().addDays(-30);
        backend.setRangeDays(30);
        server.clearPaths();
        QTRY_VERIFY(!server.lastPathFor("/rates?").isEmpty());
        QVERIFY(server.lastPathFor("/rates?").contains("from=" + from.toString(Qt::ISODate)));

        // Coverage follows the base: another base has other bounds.
        server.route("/coverage", R"({"base":"IDR","start_date":"1993-01-05","end_date":"2026-12-17"})");
        backend.setBase("IDR");
        QTRY_COMPARE(backend.earliest(), QString("1993-01-05"));
    }

    void backendSaysWhereARateComesFrom() {
        // A pair's aggregated rate hides which bank sent it and on what day, so
        // the sources pane carries each source's own date and flags one that
        // published earlier than the aggregate.
        QTemporaryDir dir;
        RatesServer server;
        server.respond(kRates);
        server.route("/providers", R"([
            {"key":"BI","name":"Bank Indonesia"},
            {"key":"BOC","name":"Bank of China"}
        ])");
        server.route("/rate/", R"({"date":"2026-12-17","base":"USD","quote":"IDR","rate":18418,
            "providers":[{"key":"BI","date":"2026-12-17","rate":18417},
                         {"key":"BOC","date":"2026-12-16","rate":18316}]})");
        Backend backend(server.base(), dir.path() + "/missing.json");
        QTest::qWait(100);

        QSignalSpy spy(&backend, &Backend::sourcesChanged);
        backend.loadSources("IDR");
        QTRY_COMPARE(backend.sources().value("count").toInt(), 2);
        QVERIFY(spy.count() >= 2);

        const QVariantList list = backend.sources().value("list").toList();
        QCOMPARE(list.at(0).toMap().value("name").toString(), QString("Bank Indonesia"));
        QCOMPARE(list.at(0).toMap().value("rateText").toString(), QString("18417"));
        QVERIFY(!list.at(0).toMap().value("stale").toBool());
        // Bank of China's number is a day older, and the pane says so.
        QCOMPARE(list.at(1).toMap().value("name").toString(), QString("Bank of China"));
        QCOMPARE(list.at(1).toMap().value("date").toString(), QString("2026-12-16"));
        QVERIFY(list.at(1).toMap().value("stale").toBool());
        QCOMPARE(backend.sources().value("staleCount").toInt(), 1);
        QCOMPARE(server.lastPathFor("/rate/"), QString("/rate/USD/IDR?expand=providers"));
    }

    void backendAsksForOneDate() {
        // Snapshot mode sends date= and nothing else about the window: the
        // rates exactly as they were that day.
        QTemporaryDir dir;
        QVERIFY(write(dir.path() + "/currencies.json", R"([{"iso_code":"EUR","name":"Euro","type":"currency"},
                                                             {"iso_code":"IDR","name":"Indonesian Rupiah","type":"currency"}])"));
        RatesServer server;
        server.respond(kRates);
        Backend backend(server.base(), dir.path() + "/currencies.json");

        backend.setMode("snapshot");
        backend.setSnapshotDate("2026-12-16");
        QTRY_VERIFY(!server.lastPathFor("/rates?").isEmpty());
        const QString path = server.lastPathFor("/rates?");
        QVERIFY(path.contains("date=2026-12-16"));
        QVERIFY(!path.contains("from="));
        QVERIFY(!path.contains("to="));
        QVERIFY(!path.contains("group="));
    }

    void backendAsksForAnExplicitRange() {
        // A from-to span carries both ends, groups past a quarter, and keeps
        // its ends in order when one is typed past the other.
        QTemporaryDir dir;
        RatesServer server;
        server.respond(kRates);
        Backend backend(server.base(), dir.path() + "/missing.json");

        backend.setMode("range");
        backend.setDateFrom("2025-01-01");
        backend.setDateTo("2025-12-31");
        QTRY_VERIFY(!server.lastPathFor("/rates?").isEmpty());
        QString path = server.lastPathFor("/rates?");
        QVERIFY(path.contains("from=2025-01-01"));
        QVERIFY(path.contains("to=2025-12-31"));
        QVERIFY(path.contains("group=week"));

        // Ten days is short enough to keep every day.
        backend.setDateFrom("2026-12-01");
        backend.setDateTo("2026-12-10");
        // The two changes arrive while the previous request is in flight, so
        // the second asks again rather than being dropped: wait for that one.
        QTRY_VERIFY_WITH_TIMEOUT(server.lastPathFor("/rates?").contains("from=2026-12-01")
                                 && server.lastPathFor("/rates?").contains("to=2026-12-10"), 5000);
        QVERIFY(!server.lastPathFor("/rates?").contains("group="));

        // From after to is refused rather than asked for: the to follows the
        // from so the span is never empty.
        backend.setDateFrom("2026-12-20");
        QCOMPARE(backend.dateTo(), QString("2026-12-20"));
    }

    void backendReadsCurrencySymbolsAndStarts() {
        // /currency/{code} brings the symbol the table shows and the first date
        // the currency exists, which marks a pair whose history starts late.
        QTemporaryDir dir;
        QVERIFY(write(dir.path() + "/currencies.json", R"([{"iso_code":"IDR","name":"Indonesian Rupiah","type":"currency"},
                                                             {"iso_code":"ZWL","name":"Zimbabwe Dollar","type":"currency"}])"));
        RatesServer server;
        server.route("/currency/IDR", R"({"iso_code":"IDR","iso_numeric":"360","name":"Indonesian Rupiah",
                                           "symbol":"Rp","type":"currency","start_date":"1993-01-05"})");
        server.route("/currency/ZWL", R"({"iso_code":"ZWL","iso_numeric":"932","name":"Zimbabwe Dollar",
                                           "symbol":"Z$","type":"currency","start_date":"2020-01-01"})");
        server.route("/currency/USD", R"({"iso_code":"USD","symbol":"$","start_date":"1948-06-21"})");
        server.route("/coverage", R"({"base":"USD","start_date":"2020-01-01","end_date":"2026-12-17"})");
        server.respond(kRates);
        Backend backend(server.base(), dir.path() + "/currencies.json");

        QTRY_COMPARE(backend.symbolOf("IDR"), QString("Rp"));
        QCOMPARE(backend.symbolOf("USD"), QString("$"));
        QCOMPARE(backend.startOf("IDR"), QString("1993-01-05"));
        QTRY_VERIFY(server.lastPathFor("/currency/IDR").size() > 0);
        // Only the base and the watched pairs are asked about.
        QVERIFY(server.lastPathFor("/currency/ZWL").isEmpty());
    }

    void backendGroupsAQuarterByWeek() {
        // Past a quarter and inside a year, weekly bars; past a year, monthly.
        QTemporaryDir dir;
        RatesServer server;
        server.respond(kRates);
        Backend backend(server.base(), dir.path() + "/missing.json");

        backend.setMode("range");
        backend.setDateFrom("2025-01-01");
        backend.setDateTo("2025-06-30");
        QTRY_VERIFY(server.lastPathFor("/rates?").contains("group=week"));
        QVERIFY(!server.lastPathFor("/rates?").contains("group=month"));

        backend.setDateTo("2026-06-30");
        QTRY_VERIFY(server.lastPathFor("/rates?").contains("group=month"));
    }

    void backendShowsOneBankAndTheAggregate() {
        // Choosing a bank sends providers=, and the status line says whose
        // rates these are; clearing it asks for the aggregate again.
        QTemporaryDir dir;
        RatesServer server;
        server.route("/providers", R"([{"key":"BI","name":"Bank Indonesia","country_code":"ID","rate_type":"transaction"}])");
        server.respond(kRates);
        Backend backend(server.base(), dir.path() + "/missing.json");

        QSignalSpy spy(&backend, &Backend::providerFilterChanged);
        backend.setProviderFilter("BI");
        QTRY_VERIFY(server.lastPathFor("/rates?").contains("providers=BI"));
        QCOMPARE(backend.providerFilter(), QString("BI"));
        QCOMPARE(spy.count(), 1);
        QTRY_COMPARE(backend.statusCode(), QString("live-provider"));
        QCOMPARE(backend.statusDetail(), QString("2,BI"));

        backend.setProviderFilter("");
        QTRY_VERIFY(!server.lastPathFor("/rates?").contains("providers="));
        QCOMPARE(backend.statusCode(), QString("live"));
        QCOMPARE(spy.count(), 2);
    }

    void sourcesCarryRateTypeAndCountry() {
        // The list payload already carries what the detail endpoint would say,
        // so each source arrives with its rate type and country.
        QTemporaryDir dir;
        RatesServer server;
        server.route("/providers", R"([
            {"key":"BI","name":"Bank Indonesia","country_code":"ID","rate_type":"transaction",
             "terms_url":"https:\/\/bi.go.id/terms","data_url":"https:\/\/bi.go.id/data"},
            {"key":"BOC","name":"Bank of China","country_code":"CN","rate_type":"reference",
             "terms_url":null,"data_url":"https:\/\/boc.cn/data"}
        ])");
        server.route("/rate/", R"({"date":"2026-12-17","base":"USD","quote":"IDR","rate":18418,
            "providers":[{"key":"BI","date":"2026-12-17","rate":18417},
                         {"key":"BOC","date":"2026-12-17","rate":18400}]})");
        server.respond(kRates);
        Backend backend(server.base(), dir.path() + "/missing.json");
        // The pane orders by name, so the names have to be in before it opens.
        QTRY_COMPARE(backend.providerName("BI"), QString("Bank Indonesia"));

        backend.loadSources("IDR");
        QTRY_COMPARE(backend.sources().value("count").toInt(), 2);
        const QVariantList list = backend.sources().value("list").toList();
        // "Bank Indonesia" sorts before "Bank of China": the comparison runs
        // past "Bank " to "I" and "of".
        QCOMPARE(list.at(0).toMap().value("name").toString(), QString("Bank Indonesia"));
        QCOMPARE(list.at(0).toMap().value("rateType").toString(), QString("transaction"));
        QCOMPARE(list.at(0).toMap().value("country").toString(), QString("ID"));
        QCOMPARE(list.at(1).toMap().value("name").toString(), QString("Bank of China"));
        QCOMPARE(list.at(1).toMap().value("rateType").toString(), QString("reference"));
        QCOMPARE(list.at(1).toMap().value("country").toString(), QString("CN"));
        // The page is the bank's terms when it has them, its data page otherwise.
        QCOMPARE(list.at(0).toMap().value("url").toString(), QString("https://bi.go.id/terms"));
        QCOMPARE(list.at(1).toMap().value("url").toString(), QString("https://boc.cn/data"));
        QCOMPARE(backend.providerName("BI"), QString("Bank Indonesia"));
    }

    void backendRestoresTheBankIntoTheTrend() {
        // The pick survives a restart, and the first request already asks for
        // that bank's weekly bars rather than the aggregate's.
        QTemporaryDir dir;
        const QString settings = dir.path() + "/settings.ini";
        {
            QSettings store(settings, QSettings::IniFormat);
            store.setValue("provider", "BI");
            store.setValue("rangeDays", 365);
        }
        RatesServer server;
        server.respond(kRates);
        Backend backend(server.base(), dir.path() + "/missing.json", settings);
        QCOMPARE(backend.providerFilter(), QString("BI"));

        backend.refresh();
        QTRY_VERIFY(server.lastPathFor("/rates?").contains("providers=BI"));
        QVERIFY(server.lastPathFor("/rates?").contains("group=week"));
        QTRY_COMPARE(backend.statusCode(), QString("live-provider"));
    }

    void themeFallsBack() {
        QTemporaryDir dir;
        Theme theme(dir.path());
        QCOMPARE(theme.accent(), QColor("#FFD60A"));
        QCOMPARE(theme.accentForeground(), QColor("black"));
        QVERIFY(!theme.light());
        QCOMPARE(theme.radius(), 0);
    }

    void themeReadsThePalette() {
        QTemporaryDir dir;
        QVERIFY(QDir(dir.path()).mkpath("theme"));
        QVERIFY(write(dir.path() + "/theme/colors.toml", "mode = \"light\"\n"
                                                         "theme_type = \"dark\"\n"
                                                         "accent = \"#112233\"\n"
                                                         "bg = #fafafa # paper\n"
                                                         "foreground = '#202020'\n"
                                                         "color1 = \"#aa0000\"\n"));

        Theme theme(dir.path());
        QCOMPARE(theme.accent(), QColor("#112233"));
        QCOMPARE(theme.accentForeground(), QColor("white"));
        QCOMPARE(theme.background(), QColor("#fafafa"));
        QCOMPARE(theme.foreground(), QColor("#202020"));
        QCOMPARE(theme.colors().value("red").value<QColor>(), QColor("#aa0000"));
        QVERIFY(theme.light());
    }

    void themeReadsShellOverridesAndTokens() {
        // Omarchy's shell.toml carries popup surface overrides, the typography
        // scale, and control chrome tokens. The task manager reads all three.
        QTemporaryDir dir;
        QVERIFY(QDir(dir.path()).mkpath("theme"));
        QVERIFY(write(dir.path() + "/theme/colors.toml", "mode = \"dark\"\n"
                                                         "accent = \"#aabbcc\"\n"
                                                         "background = \"#101010\"\n"
                                                         "foreground = \"#eeeeee\"\n"));
        QVERIFY(write(dir.path() + "/theme/shell.toml", "[popups]\n"
                                                         "background = \"#112233\"\n"
                                                         "text = \"#f0f0f0\"\n"
                                                         "[font]\n"
                                                         "base-size = 14\n"
                                                         "[controls]\n"
                                                         "normal-fill-alpha = 0.10\n"
                                                         "normal-border-width = 2\n"));
        Theme theme(dir.path());
        QCOMPARE(theme.background(), QColor("#112233"));
        QCOMPARE(theme.foreground(), QColor("#f0f0f0"));
        QCOMPARE(theme.tokens().value("font.base-size").toString(), QString("14"));
        QCOMPARE(theme.tokens().value("controls.normal-fill-alpha").toString(), QString("0.10"));
        QCOMPARE(theme.tokens().value("controls.normal-border-width").toString(), QString("2"));
    }

    void themeResolvesStateThenLegacyConfig() {
        QTemporaryDir state, emptyState, config;
        QVERIFY(QDir(state.path()).mkpath("omarchy/current/theme"));
        QVERIFY(QDir(config.path()).mkpath("omarchy/current/theme"));
        QVERIFY(write(state.path() + "/omarchy/current/theme/colors.toml",
                      "mode = \"dark\"\nbackground = \"#111111\"\naccent = \"#aaaaaa\"\nforeground = \"#ffffff\"\n"));
        QVERIFY(write(config.path() + "/omarchy/current/theme/colors.toml",
                      "mode = \"dark\"\nbackground = \"#222222\"\naccent = \"#bbbbbb\"\nforeground = \"#eeeeee\"\n"));
        EnvironmentGuard stateEnv("XDG_STATE_HOME");
        EnvironmentGuard configEnv("XDG_CONFIG_HOME");
        stateEnv.set(state.path().toUtf8());
        configEnv.set(config.path().toUtf8());
        {
            Theme theme;
            QCOMPARE(theme.background(), QColor("#111111"));
        }
        stateEnv.set(emptyState.path().toUtf8());
        {
            Theme theme;
            QCOMPARE(theme.background(), QColor("#222222"));
        }
    }

    void themeAsksHyprlandAgainOnlyWhenItReloads() {
        // The fake Hyprland lives outside the theme directory, whose changes
        // the Theme also follows.
        QTemporaryDir dir, hypr;
        const QString command = fakeHyprctl(hypr.path());
        QVERIFY(write(hypr.filePath("response.json"), "{\"int\":4}"));
        QLocalServer events;
        QVERIFY(events.listen(hypr.filePath("events.sock")));

        // Once on start, and once more when the event socket connects.
        Theme theme(dir.path(), nullptr, command, events.fullServerName());
        QTRY_VERIFY(events.hasPendingConnections());
        QLocalSocket *hyprland = events.nextPendingConnection();
        QTRY_COMPARE(lines(hypr.filePath("calls")), 2);
        QTRY_COMPARE(theme.radius(), 4);

        QVERIFY(write(hypr.filePath("response.json"), "{\"int\":10}"));
        QTest::qWait(300);
        QCOMPARE(lines(hypr.filePath("calls")), 2);
        // Events arrive in pieces; only a whole configreloaded line counts.
        hyprland->write("activewindow>>kitty,~\nconfigrel");
        hyprland->flush();
        QTest::qWait(100);
        QCOMPARE(lines(hypr.filePath("calls")), 2);
        hyprland->write("oaded>>\n");
        QTRY_COMPARE(theme.radius(), 10);
        QCOMPARE(lines(hypr.filePath("calls")), 3);
    }

    void themeReachesHyprlandOnceItListens() {
        QTemporaryDir dir, hypr;
        const QString command = fakeHyprctl(hypr.path());
        QVERIFY(write(hypr.filePath("response.json"), "{\"int\":4}"));
        Theme theme(dir.path(), nullptr, command, hypr.filePath("events.sock"));
        QTRY_COMPARE(theme.radius(), 4);

        QVERIFY(write(hypr.filePath("response.json"), "{\"int\":8}"));
        QLocalServer events;
        QVERIFY(events.listen(hypr.filePath("events.sock")));
        QTRY_VERIFY_WITH_TIMEOUT(events.hasPendingConnections(), 5000);
        QTRY_COMPARE(theme.radius(), 8);
    }

    void translatorFallsBackToEnglish() {
        QTemporaryDir dir;
        Translator translator(dir.path() + "/language", dir.path());
        QCOMPARE(translator.language(), QString("en"));
        QVERIFY(translator.translate("Main", "Save").isNull());
    }

    void translatorFollowsTheLanguageFile() {
        QTemporaryDir dir;
        QVERIFY(write(dir.path() + "/language", "pt-BR\n"));
        QVERIFY(write(dir.path() + "/pt.json", R"({"Save": "Guardar", "Open": "Abrir"})"));
        QVERIFY(write(dir.path() + "/pt-BR.json", R"({"Save": "Salvar"})"));

        Translator translator(dir.path() + "/language", dir.path());
        QCOMPARE(translator.language(), QString("pt-BR"));
        QCOMPARE(translator.translate("Main", "Save"), QString("Salvar"));
        QCOMPARE(translator.translate("Main", "Open"), QString("Abrir"));
        QVERIFY(translator.translate("Main", "Quit").isNull());
    }

    void translatorSeesAFirstPick() {
        // Before the first pick there is no ~/.config/omarchy to watch.
        QTemporaryDir dir;
        QVERIFY(write(dir.path() + "/da.json", R"({"Save": "Gem"})"));
        Translator translator(dir.path() + "/omarchy/language", dir.path());
        QVERIFY(QDir(dir.path()).mkpath("omarchy"));
        QVERIFY(write(dir.path() + "/omarchy/language", "da\n"));
        QTRY_COMPARE(translator.translate("Main", "Save"), QString("Gem"));
    }

    void translatorPicksPluralForms() {
        QTemporaryDir dir;
        QVERIFY(write(dir.path() + "/language", "ru\n"));
        QVERIFY(write(dir.path() + "/en.json", R"({"%n clips": {"one": "%n clip", "other": "%n clips"},
                                                   "%n files": {"one": "%n file", "other": "%n files"}})"));
        QVERIFY(write(dir.path() + "/ru.json", R"({"%n clips": {"one": "%n клип", "few": "%n клипа", "many": "%n клипов", "other": "%n клипа"}})"));

        Translator translator(dir.path() + "/language", dir.path());
        QCOMPARE(translator.translate("Main", "%n clips", nullptr, 21), QString("%n клип"));
        QCOMPARE(translator.translate("Main", "%n clips", nullptr, 22), QString("%n клипа"));
        QCOMPARE(translator.translate("Main", "%n clips", nullptr, 25), QString("%n клипов"));
        // An untranslated counted string falls back to English, with English rules.
        QCOMPARE(translator.translate("Main", "%n files", nullptr, 21), QString("%n files"));
    }

    void englishCatalogListsEveryString() {
        // en.json is what translators work from: every text the sources
        // translate is in it, as itself or, when counted, as its English
        // plural forms, and nothing else is.
        const QString sources = QFileInfo(QFINDTESTDATA("../src/Main.qml")).absolutePath();
        QStringList problems;
        const QMap<QString, bool> used = translatables(sources, &problems);
        const QJsonObject english = readCatalog(sources + "/i18n/en.json");
        for (auto it = used.begin(); it != used.end(); ++it) {
            const QJsonValue value = english.value(it.key());
            if (value.isUndefined())
                problems << "missing from en.json: " + it.key();
            else if (it.value() && (value.toObject().keys() != QStringList{"one", "other"}
                                    || value.toObject().value("other").toString() != it.key()))
                problems << "counted, so needs its one and other forms: " + it.key();
            else if (!it.value() && value.toString() != it.key())
                problems << "should be itself: " + it.key();
        }
        for (const QString &key : english.keys())
            if (!used.contains(key))
                problems << "in en.json but no source translates it: " + key;
        QVERIFY2(problems.isEmpty(), qPrintable(problems.join('\n')));
    }

    void catalogsMatchTheEnglishOne() {
        // A catalog may lack a string (it shows in English meanwhile), but what
        // it has translates something in en.json, with the same placeholders,
        // and a counted string has every form its language uses.
        const QString folder = QFileInfo(QFINDTESTDATA("../src/i18n/en.json")).absolutePath();
        const QJsonObject english = readCatalog(folder + "/en.json");
        QStringList problems;
        for (const QFileInfo &file : QDir(folder).entryInfoList({"*.json"}, QDir::Files)) {
            const QString code = file.completeBaseName();
            const QJsonObject catalog = readCatalog(file.filePath());
            if (catalog.isEmpty())
                problems << code + ": not a JSON object, or empty";
            // Some languages reach a form only at a million ("many" in French).
            QSet<QString> categories{"other", Translator::pluralCategory(code, 1000000)};
            for (long long n = 0; n <= 1000; ++n)
                categories << Translator::pluralCategory(code, n);
            for (auto it = catalog.begin(); it != catalog.end(); ++it) {
                const QString where = code + ": " + it.key() + ": ";
                const QJsonValue source = english.value(it.key());
                if (source.isUndefined()) {
                    problems << where + "not in en.json";
                } else if (source.isString()) {
                    if (!it.value().isString() || it.value().toString().isEmpty())
                        problems << where + "needs a translation";
                    else if (placeholders(it.value().toString()) != placeholders(it.key()))
                        problems << where + "has other placeholders than the English";
                } else {
                    const QJsonObject forms = it.value().toObject();
                    const QStringList wanted = placeholders(source.toObject().value("other").toString());
                    for (const QString &category : categories)
                        if (forms.value(category).toString().isEmpty())
                            problems << where + "needs its " + category + " form";
                    // A form other than "other" may say its number in words.
                    for (auto form = forms.begin(); form != forms.end(); ++form) {
                        const QStringList has = placeholders(form.value().toString());
                        QStringList needed = wanted;
                        if (form.key() != "other")
                            needed.removeIf([&](const QString &p) { return p.endsWith('n') && !has.contains(p); });
                        if (has != needed)
                            problems << where + form.key() + " has other placeholders than the English";
                    }
                }
            }
        }
        QVERIFY2(problems.isEmpty(), qPrintable(problems.join('\n')));
    }

    void windowLoadsAndAnswersTheKeyboard() {
        // A temp language, theme, catalog, and server, so the test never
        // depends on the desktop's or the network.
        QTemporaryDir dir;
        QVERIFY(write(dir.path() + "/currencies.json", R"([{"iso_code":"EUR","name":"Euro","type":"currency"},
                                                             {"iso_code":"IDR","name":"Indonesian Rupiah","type":"currency"},
                                                             {"iso_code":"CHF","name":"Swiss Franc","type":"currency"},
                                                             {"iso_code":"AAVE","name":"Aave","type":"crypto"}])"));
        QVERIFY(QDir(dir.path()).mkpath("theme"));
        QVERIFY(write(dir.path() + "/theme/colors.toml", "mode = \"dark\"\n"
                                                         "accent = \"#5de4c7\"\n"
                                                         "background = \"#10151c\"\n"
                                                         "foreground = \"#e4f0fb\"\n"
                                                         "muted = \"#000000\"\n"));
        QVERIFY(write(dir.path() + "/theme/shell.toml", "[popups]\n"
                                                         "background = \"#1b1e28\"\n"
                                                         "text = \"#e4f0fb\"\n"
                                                         "[font]\n"
                                                         "base-size = 13\n"
                                                         "[controls]\n"
                                                         "normal-fill-alpha = 0.12\n"));
        Translator translator(dir.path() + "/language");
        QCoreApplication::installTranslator(&translator);
        Theme theme(dir.path());
        RatesServer server;
        server.respond(kRates);
        server.route("/providers", R"([{"key":"BI","name":"Bank Indonesia"},
                                        {"key":"BOC","name":"Bank of China"}])");
        server.route("/currency/AAVE", R"({"iso_code":"AAVE","name":"Aave","symbol":"AAVE",
            "type":"crypto","start_date":"2020-10-10"})");
        server.route("/rate/", R"({"date":"2026-12-17","base":"USD","quote":"IDR","rate":18418,
            "providers":[{"key":"BI","date":"2026-12-17","rate":18417},
                         {"key":"BOC","date":"2026-12-16","rate":18316}]})");
        Backend backend(server.base(), dir.path() + "/currencies.json");

        QQmlApplicationEngine engine;
        QStringList warnings;
        connect(&engine, &QQmlEngine::warnings, this, [&](const QList<QQmlError> &errors) {
            for (const auto &error : errors)
                warnings << error.toString();
        });
        engine.rootContext()->setContextProperty("translator", &translator);
        engine.rootContext()->setContextProperty("theme", &theme);
        engine.rootContext()->setContextProperty("backend", &backend);
        engine.load(QUrl("qrc:/Main.qml"));
        QVERIFY(!engine.rootObjects().isEmpty());
        auto *window = qobject_cast<QQuickWindow *>(engine.rootObjects().first());
        QVERIFY(window);
        QVERIFY(QTest::qWaitForWindowExposed(window));
        window->requestActivate();
        QVERIFY(QTest::qWaitForWindowActive(window));

        // shell.toml popup surfaces and the typography scale reach the window;
        // the muted color is derived from the foreground like the task manager.
        QCOMPARE(window->property("bg").value<QColor>(), QColor("#1b1e28"));
        QCOMPARE(window->property("fg").value<QColor>(), QColor("#e4f0fb"));
        QCOMPARE(window->property("baseSize").toDouble(), 13.0);
        QVERIFY(qAbs(window->property("layoutScale").toDouble() - 13.0 / 12.0) < 1e-9);
        QVERIFY(window->property("muted").value<QColor>() != QColor("#000000"));

        // The window fetches on its own, and the table shows both pairs.
        QTRY_COMPARE(backend.rows().size(), 2);
        auto *pairCount = item(window->contentItem(), "pairCount");
        QVERIFY(pairCount);
        QTRY_COMPARE(pairCount->property("text").toString(), QString("2"));

        // The base picker carries the whole catalogue, not only fiat defaults.
        auto *baseBox = item(window->contentItem(), "baseBox");
        QVERIFY(baseBox);
        bool offersAsset = false;
        for (int i = 0; i < baseBox->property("count").toInt(); ++i) {
            QString code;
            QMetaObject::invokeMethod(baseBox, "textAt", Q_RETURN_ARG(QString, code), Q_ARG(int, i));
            if (code == QLatin1String("AAVE"))
                offersAsset = true;
        }
        QVERIFY(offersAsset);

        // Moving down selects EUR, and C copies that row's rate.
        server.clearPaths();
        QTest::keyClick(window, Qt::Key_Down);
        QTest::keyClick(window, 'C');
        QCOMPARE(QGuiApplication::clipboard()->text(), QString("1 USD = 0.9500 EUR (2026-12-17)"));

        // Space fetches again.
        server.clearPaths();
        QTest::keyClick(window, Qt::Key_Space);
        QTRY_VERIFY(!server.lastPathFor("/rates?").isEmpty());

        auto *helpOverlay = window->findChild<QObject *>("help");
        QTest::keyClick(window, Qt::Key_Question);
        QTRY_VERIFY(helpOverlay->property("opened").toBool());
        // A popup animates out: `opened` drops at once, `visible` after.
        QTest::keyClick(window, Qt::Key_Escape);
        QTRY_VERIFY(!helpOverlay->property("visible").toBool());

        // S shows where the selected rate comes from, and the pane carries a
        // source that published earlier than the aggregate.
        auto *sources = window->findChild<QObject *>("sourcesDialog");
        QVERIFY(sources);
        QTest::keyClick(window, 'S');
        QTRY_VERIFY(sources->property("opened").toBool());
        QTRY_COMPARE(backend.sources().value("count").toInt(), 2);
        QTest::keyClick(window, Qt::Key_Escape);
        QTRY_VERIFY(!sources->property("visible").toBool());

        // A adds a pair: the field takes the keyboard, the dialog's own keys
        // don't leak to the window, and Enter adds the code.
        auto *add = window->findChild<QObject *>("addDialog");
        QVERIFY(add);
        QTest::keyClick(window, 'A');
        QTRY_VERIFY(add->property("opened").toBool());
        QTest::keyClick(window, 'C');
        QTest::keyClick(window, 'H');
        QTest::keyClick(window, 'F');
        QTest::keyClick(window, Qt::Key_Return);
        QTRY_VERIFY(!add->property("visible").toBool());
        QVERIFY(backend.targets().contains("CHF"));

        // Four-character crypto codes fit the field and fetch their symbol.
        QTest::keyClick(window, 'A');
        QTRY_VERIFY(add->property("opened").toBool());
        QTest::keyClick(window, 'A');
        QTest::keyClick(window, 'A');
        QTest::keyClick(window, 'V');
        QTest::keyClick(window, 'E');
        QTest::keyClick(window, Qt::Key_Return);
        QTRY_VERIFY(!add->property("visible").toBool());
        QVERIFY(backend.targets().contains("AAVE"));
        QTRY_COMPARE(backend.symbolOf("AAVE"), QString("AAVE"));

        // Editing shell.toml restyles the open window: popup colors, the type
        // scale, and PanelButton fills all depend on theme.tokens.
        auto *refresh = window->findChild<QQuickItem *>("refreshButton");
        if (!refresh)
            refresh = item(window->contentItem(), "refreshButton");
        QVERIFY(refresh);
        auto *refreshBackground = qobject_cast<QQuickItem *>(refresh->property("background").value<QObject *>());
        QVERIFY(refreshBackground);
        const QColor fillBefore = refreshBackground->property("color").value<QColor>();
        QVERIFY(write(dir.path() + "/theme/shell.toml", "[popups]\n"
                                                         "background = \"#20242c\"\n"
                                                         "text = \"#e4f0fb\"\n"
                                                         "[font]\n"
                                                         "base-size = 16\n"
                                                         "[controls]\n"
                                                         "normal-fill-alpha = 0.50\n"));
        QTRY_COMPARE(window->property("baseSize").toDouble(), 16.0);
        QTRY_COMPARE(window->property("bg").value<QColor>(), QColor("#20242c"));
        QTRY_VERIFY(qAbs(window->property("layoutScale").toDouble() - 16.0 / 12.0) < 1e-9);
        QTRY_VERIFY(refreshBackground->property("color").value<QColor>() != fillBefore);

        QVERIFY2(warnings.isEmpty(), qPrintable(warnings.join('\n')));
        QCoreApplication::removeTranslator(&translator);
    }
};

QTEST_MAIN(qtfrankfurterTests)
#include "qtfrankfurter_tests.moc"
