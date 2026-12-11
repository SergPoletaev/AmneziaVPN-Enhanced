"""Preserve modern subscription classification when legacy build endpoints are absent."""
from pathlib import Path
import subprocess
import sys

SOURCE = "client/core/utils/serverConfigUtils.cpp"
TEST = "client/tests/api/testGatewayServiceImport.cpp"

def git(root, *args):
    proc = subprocess.run(["git", *args], cwd=root, stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
    output = proc.stdout.decode("utf-8", errors="replace").strip()
    if proc.returncode:
        print(output, file=sys.stderr, flush=True)
        raise RuntimeError(f"git {' '.join(args)} exited {proc.returncode}")
    return output

def replace(path, old, new):
    data = path.read_bytes().decode("utf-8").replace("\r\n", "\n")
    if data.count(old) != 1:
        raise RuntimeError("Unexpected upstream anchor in " + str(path) + ": " + old)
    path.write_bytes(data.replace(old, new).encode("utf-8"))

def main(root):
    if git(root, "status", "--porcelain"):
        raise RuntimeError("Candidate must be clean")
    # QString::contains(empty) is true. A missing build-time endpoint must
    # never turn an arbitrary imported legacy config into PremiumV1/FreeV2.
    replace(root / SOURCE, 'if (apiEndpointValue.contains(premiumV1Endpoint)) {',
            'if (!premiumV1Endpoint.isEmpty() && !apiEndpointValue.isEmpty() && apiEndpointValue.contains(premiumV1Endpoint)) {')
    replace(root / SOURCE, 'if (apiEndpointValue.contains(freeV2Endpoint)) {',
            'if (!freeV2Endpoint.isEmpty() && !apiEndpointValue.isEmpty() && apiEndpointValue.contains(freeV2Endpoint)) {')
    replace(root / TEST, '    void importsCompressedGatewayConfig()', '''    void enhancedUnconfiguredLegacyEndpoints()
    {
        using namespace serverConfigUtils;
        QJsonObject config = gatewayServerConfig(ConfigSource::Telegram);
        config[apiDefs::key::apiEndpoint] = QStringLiteral("");
        auto type = configTypeFromJson(config);
        QVERIFY(!isLegacyApiSubscription(type));

        if (QStringLiteral(PREM_V1_ENDPOINT).isEmpty() && QStringLiteral(FREE_V2_ENDPOINT).isEmpty()) {
            config[apiDefs::key::apiEndpoint] = QStringLiteral("https://unconfigured.example.org/");
            QVERIFY(!isLegacyApiSubscription(configTypeFromJson(config)));
            config[apiDefs::key::apiConfig] = QJsonObject{
                {apiDefs::key::serviceType, QStringLiteral("amnezia-premium")}
            };
            QCOMPARE(configTypeFromJson(config), ConfigType::AmneziaPremiumV2);
        }
    }

    void enhancedModernSubscriptionClassification()
    {
        using namespace serverConfigUtils;
        auto config = gatewayServerConfig();
        const QList<QPair<QString, ConfigType>> cases {
            {QStringLiteral("amnezia-premium"), ConfigType::AmneziaPremiumV2},
            {QStringLiteral("amnezia-free"), ConfigType::AmneziaFreeV3},
            {QStringLiteral("external-premium"), ConfigType::ExternalPremium}
        };
        for (const auto &entry : cases) {
            config[apiDefs::key::apiConfig] = QJsonObject{{apiDefs::key::serviceType, entry.first}};
            QCOMPARE(configTypeFromJson(config), entry.second);
            QVERIFY(isApiV2Subscription(entry.second));
        }
    }

    void importsCompressedGatewayConfig()''')
    replace(root / TEST, '#include <QJsonArray>', '#include <QCryptographicHash>\n#include <QJsonArray>')
    replace(root / TEST, '    void enhancedModernSubscriptionClassification()', '''    void enhancedProductionPublicProfile()
    {
        QByteArray pem = QByteArray::fromBase64(QByteArray(PROD_AGW_PUBLIC_KEY_B64));
        QVERIFY(pem.startsWith("-----BEGIN PUBLIC KEY-----"));
        QVERIFY(pem.trimmed().endsWith("-----END PUBLIC KEY-----"));
        pem.replace("-----BEGIN PUBLIC KEY-----", "");
        pem.replace("-----END PUBLIC KEY-----", "");
        pem.replace("\\n", "");
        pem.replace("\\r", "");
        const QByteArray der = QByteArray::fromBase64(pem);
        QCOMPARE(QCryptographicHash::hash(der, QCryptographicHash::Sha256).toHex(),
                 QByteArray("366c5a9a012aaecd10c4abdc0d63c42ee081dbb24dea1226efa8c738ba9abff5"));
        const auto primary = QStringLiteral(PROD_S3_ENDPOINT).split(QStringLiteral(", "), Qt::SkipEmptyParts);
        const auto fallback = QStringLiteral(FALLBACK_S3_ENDPOINT).split(QStringLiteral(", "), Qt::SkipEmptyParts);
        QCOMPARE(primary.size(), qsizetype(4));
        QCOMPARE(fallback.size(), qsizetype(3));
    }

    void enhancedModernSubscriptionClassification()''')
    expected = {SOURCE, TEST}
    git(root, "add", "--", *sorted(expected))
    if set(git(root, "diff", "--cached", "--name-only").splitlines()) != expected:
        raise RuntimeError("Unexpected subscription integration scope")
    git(root, "diff", "--cached", "--check")
    git(root, "commit", "-m", "Enhanced: do not match empty legacy subscription endpoints")
    if git(root, "status", "--porcelain"):
        raise RuntimeError("Candidate not clean")

if __name__ == "__main__":
    main(Path(sys.argv[1]).resolve())
