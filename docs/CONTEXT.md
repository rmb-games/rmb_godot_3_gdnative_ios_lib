# Библиотеки для iOS

Версия GDNative и имена пакетов указаны в [project.json](../project.json).

Для каждой библиотеки [генератор](../tools/build.py) читает `Services/<имя>/api.json` и связывает `Service.swift` с [NativeScript](../Bridge/NativeScript.h). [RMBEvents](../Host/RMBEvents.m) передаёт события из хоста. [AdService](../Services/ad_service/Service.swift) возвращает только результат атрибуции. Описание подключения и границы поддержки приведены в [README](../README.md).
