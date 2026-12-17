#pragma once

#include <QHash>
#include <QNetworkAccessManager>
#include <QObject>
#include <QStringList>
#include <QUrl>
#include <QVariantList>
#include <QVariantMap>

class QNetworkReply;

// The app's one job: keep the Frankfurter reference rates for the pairs the
// user watches, say honestly when they can't be read, and show where each
// number comes from.
class Backend : public QObject {
    Q_OBJECT
    Q_PROPERTY(QVariantList rows READ rows NOTIFY rowsChanged)
    Q_PROPERTY(QStringList targets READ targets NOTIFY targetsChanged)
    Q_PROPERTY(QVariantList currencies READ currencies NOTIFY currenciesChanged)
    Q_PROPERTY(QString base READ base WRITE setBase NOTIFY baseChanged)
    Q_PROPERTY(int rangeDays READ rangeDays WRITE setRangeDays NOTIFY rangeChanged)
    Q_PROPERTY(bool busy READ busy NOTIFY busyChanged)
    // A code and its argument rather than a finished sentence: the window
    // translates them, and a language switch re-renders its bindings.
    Q_PROPERTY(QString statusCode READ statusCode NOTIFY statusChanged)
    Q_PROPERTY(QString statusDetail READ statusDetail NOTIFY statusChanged)
    Q_PROPERTY(QString updated READ updated NOTIFY rowsChanged)
    // What Frankfurter holds for the current base, so a range picker never
    // offers history that isn't there.
    Q_PROPERTY(QString earliest READ earliest NOTIFY coverageChanged)
    Q_PROPERTY(QString latest READ latest NOTIFY coverageChanged)
    // The bank sentinels behind the selected pair's rate.
    Q_PROPERTY(QVariantMap sources READ sources NOTIFY sourcesChanged)
    Q_PROPERTY(QString sourcesQuote READ sourcesQuote NOTIFY sourcesChanged)
    Q_PROPERTY(bool sourcesBusy READ sourcesBusy NOTIFY sourcesChanged)

public:
    // Tests pass a server and a catalog of their own; the app uses Frankfurter
    // and the catalog compiled in beside it. A settings file persists the base,
    // the range, the watched pairs, and whatever the window keeps there; tests
    // pass none, so they never read or write the user's own.
    explicit Backend(const QUrl &apiBase = {}, const QString &catalog = {}, const QString &settingsFile = {},
                     QObject *parent = nullptr);

    QVariantList rows() const { return m_rows; }
    QStringList targets() const { return m_targets; }
    QVariantList currencies() const { return m_currencies; }
    QString base() const { return m_base; }
    void setBase(const QString &base);
    int rangeDays() const { return m_rangeDays; }
    void setRangeDays(int days);
    bool busy() const { return m_busy; }
    QString statusCode() const { return m_statusCode; }
    QString statusDetail() const { return m_statusDetail; }
    QString updated() const { return m_updated; }
    QString earliest() const { return m_earliest; }
    QString latest() const { return m_latest; }
    QVariantMap sources() const { return m_sources; }
    QString sourcesQuote() const { return m_sourcesQuote; }
    bool sourcesBusy() const { return m_sourcesReply != nullptr; }

    Q_INVOKABLE void refresh();
    Q_INVOKABLE void addTarget(const QString &code);
    Q_INVOKABLE void removeTarget(const QString &code);
    Q_INVOKABLE void copyRate(int index);
    Q_INVOKABLE void copyQuote(const QString &quote);
    Q_INVOKABLE void copyCsv();
    Q_INVOKABLE void loadSources(const QString &quote);
    Q_INVOKABLE QString nameOf(const QString &code) const;
    Q_INVOKABLE QString csv() const;
    Q_INVOKABLE QString preference(const QString &key, const QString &fallback = {}) const;
    Q_INVOKABLE void savePreference(const QString &key, const QString &value);

signals:
    void rowsChanged();
    void targetsChanged();
    void currenciesChanged();
    void baseChanged();
    void rangeChanged();
    void busyChanged();
    void statusChanged();
    void coverageChanged();
    void sourcesChanged();

private:
    void setStatus(const QString &code, const QString &detail = {});
    void saveTargets();
    void loadCatalog(const QString &path);
    void fetch();
    void fetchCoverage();
    void fetchProviders();
    void read(const QByteArray &body);
    void readCoverage(const QByteArray &body);
    void readSources(const QByteArray &body);
    void readProviders(const QByteArray &body);
    void rebuildRows();

    QUrl m_apiBase;
    QNetworkAccessManager m_network;
    QString m_settingsFile;
    QHash<QString, QString> m_preferences;
    QVariantList m_rows;
    QStringList m_targets;
    QVariantList m_currencies;
    QHash<QString, QString> m_names;
    // quote -> [{date, rate}] in the order the API returned them.
    QHash<QString, QVariantList> m_series;
    QString m_base = "USD";
    int m_rangeDays = 30;
    bool m_busy = false;
    bool m_loaded = false;
    QString m_statusCode = "starting";
    QString m_statusDetail;
    QString m_updated;
    QString m_earliest;
    QString m_latest;
    // The provider endpoint's names, fetched once, so the sources pane can say
    // which central bank a key is.
    QHash<QString, QString> m_providerNames;
    QVariantMap m_sources;
    QString m_sourcesQuote;
    QNetworkReply *m_sourcesReply = nullptr;
};
