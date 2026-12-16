#pragma once
#include <QObject>
class EnhancedRuManagedTest : public QObject
{
    Q_OBJECT
private slots:
    void ownership();
    void suppression();
    void profiles();
    void large();
};
