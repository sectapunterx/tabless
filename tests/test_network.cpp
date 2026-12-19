// Settings → Network: the config's rules, and heap::net::Network
// applying them to every manager — the proxy per request, the company CA,
// the client certificate, and a refused certificate that goes through only
// once the user trusts that very certificate for that host.
#include "net/Network.h"
#include "net/NetworkConfig.h"

#include <QCoreApplication>
#include <QElapsedTimer>
#include <QFile>
#include <QJsonArray>
#include <QJsonObject>
#include <QNetworkProxyFactory>
#include <QNetworkProxyQuery>
#include <QNetworkReply>
#include <QSignalSpy>
#include <QSslConfiguration>
#include <QSslKey>
#include <QSslServer>
#include <QSslSocket>
#include <QTemporaryDir>

#include <gtest/gtest.h>

using namespace heap::net;

namespace {

QString fixture(const QString& name) {
  return QStringLiteral(HEAP_TLS_FIXTURES_DIR "/") + name;
}

QSslCertificate serverCert() {
  QFile f(fixture(QStringLiteral("server-cert.pem")));
  EXPECT_TRUE(f.open(QIODevice::ReadOnly));
  return QSslCertificate(f.readAll(), QSsl::Pem);
}

QList<QNetworkProxy> ask(QNetworkAccessManager* nam, const QString& url) {
  return nam->proxyFactory()->queryProxy(QNetworkProxyQuery(QUrl(url)));
}

class NetworkTest : public ::testing::Test {
 protected:
  void SetUp() override {
    Network::instance().resetForTests();
  }

  void TearDown() override {
    Network::instance().resetForTests();
  }
};

}  // namespace

// ── The config ──

TEST(NetworkConfig, ReadsAndWritesTheSettingsObjectWithoutSecrets) {
  const QJsonObject in{{QStringLiteral("proxyMode"), QStringLiteral("manual")},
                       {QStringLiteral("proxyType"), QStringLiteral("socks5")},
                       {QStringLiteral("proxyHost"), QStringLiteral(" proxy.corp.local ")},
                       {QStringLiteral("proxyPort"), 1080},
                       {QStringLiteral("proxyUser"), QStringLiteral("me")},
                       {QStringLiteral("proxyPassword"), QStringLiteral("never read from here")},
                       {QStringLiteral("noProxy"), QStringLiteral("Corp.Local, *.lab.local 10.0.0.5")},
                       {QStringLiteral("caFile"), QStringLiteral("C:/certs/root.pem")}};
  const NetworkConfig c = NetworkConfig::fromJson(in);
  EXPECT_EQ(c.proxyMode, ProxyMode::Manual);
  EXPECT_TRUE(c.proxySocks);
  EXPECT_EQ(c.proxyHost, QStringLiteral("proxy.corp.local"));
  EXPECT_EQ(c.proxyPort, 1080);
  EXPECT_TRUE(c.proxyPassword.isEmpty());
  EXPECT_EQ(c.noProxy, (QStringList{QStringLiteral("corp.local"), QStringLiteral("lab.local"), QStringLiteral("10.0.0.5")}));

  const QJsonObject out = c.toJson();
  EXPECT_FALSE(out.contains(QStringLiteral("proxyPassword")));
  EXPECT_FALSE(out.contains(QStringLiteral("clientCertPassword")));
  EXPECT_EQ(NetworkConfig::fromJson(out), c);
}

TEST(NetworkConfig, DefaultsToTheSystemProxyAndDropsNonsense) {
  const NetworkConfig c =
      NetworkConfig::fromJson({{QStringLiteral("proxyMode"), QStringLiteral("carrier pigeon")}, {QStringLiteral("proxyPort"), 70000}});
  EXPECT_EQ(c.proxyMode, ProxyMode::System);
  EXPECT_EQ(c.proxyPort, 0);
  EXPECT_EQ(NetworkConfig{}, NetworkConfig::fromJson({}));
}

TEST(NetworkConfig, LoopbackAndListedHostsGoAroundTheProxy) {
  NetworkConfig c;
  c.noProxy = parseHostList(QStringLiteral("corp.local"));
  EXPECT_TRUE(bypassesProxy(c, QStringLiteral("127.0.0.1")));
  EXPECT_TRUE(bypassesProxy(c, QStringLiteral("[::1]")));
  EXPECT_TRUE(bypassesProxy(c, QStringLiteral("localhost")));
  EXPECT_TRUE(bypassesProxy(c, QStringLiteral("corp.local")));
  EXPECT_TRUE(bypassesProxy(c, QStringLiteral("Jira.Corp.Local.")));
  EXPECT_FALSE(bypassesProxy(c, QStringLiteral("notcorp.local")));
  EXPECT_FALSE(bypassesProxy(c, QStringLiteral("github.com")));
}

TEST(NetworkConfig, TheProxyForEachMode) {
  NetworkConfig c;
  EXPECT_TRUE(proxiesFor(c, QStringLiteral("github.com")).isEmpty()) << "system: the OS answers";

  c.proxyMode = ProxyMode::None;
  ASSERT_EQ(proxiesFor(c, QStringLiteral("github.com")).size(), 1);
  EXPECT_EQ(proxiesFor(c, QStringLiteral("github.com")).first().type(), QNetworkProxy::NoProxy);

  c.proxyMode = ProxyMode::Manual;
  EXPECT_EQ(proxyProblem(c), QStringLiteral("noHost"));
  EXPECT_EQ(proxiesFor(c, QStringLiteral("github.com")).first().type(), QNetworkProxy::NoProxy) << "a half-filled manual proxy is not used";
  c.proxyHost = QStringLiteral("http://proxy");
  EXPECT_EQ(proxyProblem(c), QStringLiteral("badHost"));
  c.proxyHost = QStringLiteral("proxy.corp.local");
  EXPECT_EQ(proxyProblem(c), QStringLiteral("noPort"));
  c.proxyPort = 3128;
  c.proxyUser = QStringLiteral("me");
  c.proxyPassword = QStringLiteral("pw");
  EXPECT_TRUE(proxyProblem(c).isEmpty());
  const QNetworkProxy p = proxiesFor(c, QStringLiteral("github.com")).first();
  EXPECT_EQ(p.type(), QNetworkProxy::HttpProxy);
  EXPECT_EQ(p.hostName(), QStringLiteral("proxy.corp.local"));
  EXPECT_EQ(p.port(), 3128);
  EXPECT_EQ(p.user(), QStringLiteral("me"));
  EXPECT_EQ(p.password(), QStringLiteral("pw"));
  EXPECT_EQ(proxiesFor(c, QStringLiteral("127.0.0.1")).first().type(), QNetworkProxy::NoProxy);

  c.proxySocks = true;
  EXPECT_EQ(proxiesFor(c, QStringLiteral("github.com")).first().type(), QNetworkProxy::Socks5Proxy);
}

TEST(NetworkConfig, TrustIsPerHostAndCertificate) {
  NetworkConfig c;
  const QString sha = certificateSha256(serverCert());
  ASSERT_EQ(sha.size(), 64);
  EXPECT_FALSE(isTrusted(c, QStringLiteral("jira.corp.local"), sha));
  EXPECT_TRUE(addTrusted(c, QStringLiteral("Jira.Corp.Local"), sha.toUpper()));
  EXPECT_FALSE(addTrusted(c, QStringLiteral("jira.corp.local"), sha)) << "once";
  EXPECT_FALSE(addTrusted(c, QStringLiteral("x"), QStringLiteral("not a digest")));
  EXPECT_TRUE(isTrusted(c, QStringLiteral("jira.corp.local"), sha));
  EXPECT_FALSE(isTrusted(c, QStringLiteral("gitlab.corp.local"), sha)) << "another host is asked again";

  const NetworkConfig back = NetworkConfig::fromJson(c.toJson());
  EXPECT_TRUE(isTrusted(back, QStringLiteral("jira.corp.local"), sha));
  EXPECT_TRUE(removeTrusted(c, QStringLiteral("jira.corp.local"), sha));
  EXPECT_FALSE(isTrusted(c, QStringLiteral("jira.corp.local"), sha));

  EXPECT_EQ(formatFingerprint(QStringLiteral("ab12cd")), QStringLiteral("AB:12:CD"));
}

// ── Network applies it ──

TEST_F(NetworkTest, AnIncompleteManualProxyFailsWithoutConnectingDirectly) {
  NetworkConfig c;
  c.proxyMode = ProxyMode::Manual;
  Network::instance().setConfig(c);
  std::unique_ptr<QNetworkAccessManager> nam(Network::instance().createManager());
  QNetworkReply* reply = nam->get(QNetworkRequest(QUrl(QStringLiteral("https://example.invalid/"))));
  QSignalSpy finished(reply, &QNetworkReply::finished);
  ASSERT_TRUE(finished.wait(1000));
  EXPECT_EQ(reply->error(), QNetworkReply::ProxyNotFoundError);
  EXPECT_TRUE(reply->isFinished());
  EXPECT_TRUE(reply->readAll().isEmpty());
  reply->deleteLater();
}

TEST_F(NetworkTest, DismissedCertificatesStayDismissedUntilRestart) {
  Network& net = Network::instance();
  const QSslCertificate cert = serverCert();
  const QString sha = certificateSha256(cert);
  net.noteRejected(QStringLiteral("jira.corp.local"), cert, {});
  ASSERT_EQ(net.rejected().size(), 1);
  net.dismissRejected(QStringLiteral("jira.corp.local"), sha);
  net.noteRejected(QStringLiteral("jira.corp.local"), cert, {});
  EXPECT_TRUE(net.rejected().isEmpty());
  EXPECT_FALSE(net.trusts(QStringLiteral("jira.corp.local"), sha));
  net.noteRejected(QStringLiteral("git.corp.local"), cert, {});
  ASSERT_EQ(net.rejected().size(), 1);
  EXPECT_EQ(net.rejected().first().host, QStringLiteral("git.corp.local"));
  net.resetForTests();
  net.noteRejected(QStringLiteral("jira.corp.local"), cert, {});
  EXPECT_EQ(net.rejected().size(), 1);
}

TEST_F(NetworkTest, EveryManagerFollowsTheConfigAtOnce) {
  const std::unique_ptr<QNetworkAccessManager> nam(Network::instance().createManager());
  const QList<QNetworkProxy> before = ask(nam.get(), QStringLiteral("https://github.com/"));
  EXPECT_EQ(before, QNetworkProxyFactory::proxyForQuery(QNetworkProxyQuery(QUrl(QStringLiteral("https://github.com/")))))
      << "system mode keeps what Qt did before there was a setting";

  NetworkConfig c;
  c.proxyMode = ProxyMode::Manual;
  c.proxyHost = QStringLiteral("proxy.corp.local");
  c.proxyPort = 3128;
  Network::instance().setConfig(c);
  ASSERT_FALSE(ask(nam.get(), QStringLiteral("https://github.com/")).isEmpty());
  EXPECT_EQ(ask(nam.get(), QStringLiteral("https://github.com/")).first().hostName(), QStringLiteral("proxy.corp.local"));
  EXPECT_EQ(ask(nam.get(), QStringLiteral("http://127.0.0.1:51789/")).first().type(), QNetworkProxy::NoProxy)
      << "the sign-in listener on this computer is never proxied";

  c.proxyMode = ProxyMode::None;
  Network::instance().setConfig(c);
  EXPECT_EQ(ask(nam.get(), QStringLiteral("https://github.com/")).first().type(), QNetworkProxy::NoProxy);
}

TEST_F(NetworkTest, CompanyCaIsAddedToTheSystemsForHttpsOnly) {
  NetworkConfig c;
  c.caFile = fixture(QStringLiteral("server-cert.pem"));
  Network::instance().setConfig(c);
  EXPECT_EQ(Network::instance().tlsStatus().caCount, 1);
  EXPECT_TRUE(Network::instance().tlsStatus().caError.isEmpty());

  const QNetworkRequest https = Network::instance().prepared(QNetworkRequest(QUrl(QStringLiteral("https://jira.corp.local/"))));
  const QList<QSslCertificate> ca = https.sslConfiguration().caCertificates();
  EXPECT_TRUE(ca.contains(serverCert()));
  EXPECT_GE(ca.size(), QSslConfiguration::systemCaCertificates().size() + 1) << "the system's roots stay";

  const QNetworkRequest http = Network::instance().prepared(QNetworkRequest(QUrl(QStringLiteral("http://jira.corp.local/"))));
  EXPECT_FALSE(http.sslConfiguration().caCertificates().contains(serverCert()));
}

TEST_F(NetworkTest, CertificateFilesThatDoNotReadSaySo) {
  const QTemporaryDir dir;
  QFile junk(dir.filePath(QStringLiteral("junk.pem")));
  ASSERT_TRUE(junk.open(QIODevice::WriteOnly));
  junk.write("not a certificate");
  junk.close();

  NetworkConfig c;
  c.caFile = junk.fileName();
  c.clientCertFile = dir.filePath(QStringLiteral("missing.p12"));
  Network::instance().setConfig(c);
  EXPECT_EQ(Network::instance().tlsStatus().caError, QStringLiteral("noCertificate"));
  EXPECT_EQ(Network::instance().tlsStatus().clientError, QStringLiteral("unreadable"));

  c.caFile = dir.filePath(QStringLiteral("missing.pem"));
  Network::instance().setConfig(c);
  EXPECT_EQ(Network::instance().tlsStatus().caError, QStringLiteral("unreadable"));
}

TEST_F(NetworkTest, ClientCertificateGoesOutWithHttpsRequests) {
  if(!QSslSocket::supportsSsl()) {
    GTEST_SKIP() << "no TLS backend";
  }
  NetworkConfig c;
  c.clientCertFile = fixture(QStringLiteral("client.p12"));
  c.clientCertPassword = QStringLiteral("wrong");
  Network::instance().setConfig(c);
  EXPECT_EQ(Network::instance().tlsStatus().clientError, QStringLiteral("badPkcs12"));

  c.clientCertPassword = QStringLiteral("secret");
  Network::instance().setConfig(c);
  const TlsStatus st = Network::instance().tlsStatus();
  if(st.clientError == QStringLiteral("badPkcs12")) {
    GTEST_SKIP() << "this TLS backend cannot open the PKCS#12 fixture";
  }
  EXPECT_TRUE(st.clientError.isEmpty());
  EXPECT_EQ(st.clientSubject, QStringLiteral("tabless-test.local"));
  const QNetworkRequest r = Network::instance().prepared(QNetworkRequest(QUrl(QStringLiteral("https://jira.corp.local/"))));
  EXPECT_EQ(r.sslConfiguration().localCertificate(), serverCert());
  EXPECT_FALSE(r.sslConfiguration().privateKey().isNull());
}

// A self-signed server: refused and noted, then — trusted by the user for
// that host and that certificate — let through.
TEST_F(NetworkTest, RefusedCertificateGoesThroughOnlyOnceTrusted) {
  if(!QSslSocket::supportsSsl()) {
    GTEST_SKIP() << "no TLS backend";
  }
  QFile keyFile(fixture(QStringLiteral("server-key.pem")));
  ASSERT_TRUE(keyFile.open(QIODevice::ReadOnly));
  QSslConfiguration serverConf = QSslConfiguration::defaultConfiguration();
  serverConf.setLocalCertificate(serverCert());
  serverConf.setPrivateKey(QSslKey(keyFile.readAll(), QSsl::Rsa, QSsl::Pem));
  serverConf.setPeerVerifyMode(QSslSocket::VerifyNone);
  QSslServer server;
  server.setSslConfiguration(serverConf);
  QObject::connect(&server, &QTcpServer::pendingConnectionAvailable, &server, [&server]() {
    while(QTcpSocket* s = server.nextPendingConnection()) {
      QObject::connect(s, &QIODevice::readyRead, s, [s]() {
        if(s->readAll().contains("\r\n\r\n")) {
          s->write("HTTP/1.1 200 OK\r\nContent-Length: 2\r\nConnection: close\r\n\r\nok");
          s->disconnectFromHost();
        }
      });
    }
  });
  ASSERT_TRUE(server.listen(QHostAddress::LocalHost));
  const QUrl url(QStringLiteral("https://127.0.0.1:%1/").arg(server.serverPort()));

  std::unique_ptr<QNetworkAccessManager> nam(Network::instance().createManager());
  const auto get = [&]() {
    QNetworkReply* reply = nam->get(QNetworkRequest(url));
    QElapsedTimer t;
    t.start();
    while(!reply->isFinished() && t.elapsed() < 10000) {
      QCoreApplication::processEvents(QEventLoop::AllEvents, 20);
    }
    reply->deleteLater();
    return std::make_pair(reply->error(), reply->readAll());
  };

  const QSignalSpy rejected(&Network::instance(), &Network::rejectedChanged);
  const auto first = get();
  EXPECT_EQ(first.first, QNetworkReply::SslHandshakeFailedError);
  ASSERT_EQ(Network::instance().rejected().size(), 1);
  const RejectedCert r = Network::instance().rejected().first();
  EXPECT_EQ(r.host, QStringLiteral("127.0.0.1"));
  EXPECT_EQ(r.sha256, certificateSha256(serverCert()));
  EXPECT_FALSE(r.errors.isEmpty());
  EXPECT_EQ(rejected.count(), 1);

  get();
  EXPECT_EQ(Network::instance().rejected().size(), 1) << "the same certificate is noted once";

  NetworkConfig c = Network::instance().config();
  ASSERT_TRUE(addTrusted(c, r.host, r.sha256));
  Network::instance().setConfig(c);
  Network::instance().dismissRejected(r.host, r.sha256);
  const auto trusted = get();
  EXPECT_EQ(trusted.first, QNetworkReply::NoError);
  EXPECT_EQ(trusted.second, QByteArray("ok"));
  EXPECT_TRUE(Network::instance().rejected().isEmpty());
}

int main(int argc, char** argv) {
  const QCoreApplication app(argc, argv);
  ::testing::InitGoogleTest(&argc, argv);
  return RUN_ALL_TESTS();
}
