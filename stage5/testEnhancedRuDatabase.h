#pragma once
#include <QObject>

class EnhancedRuDatabaseTest : public QObject
{
    Q_OBJECT
private slots:
    void domains();
    void networks();
    void invalid();
};
