# Библиотеки для iOS

Версия GDNative и имена пакетов указаны в [project.json](../project.json).

В поставке каждый сервис занимает отдельную папку `godot/bin/ios/<сервис>/` с файлами `<сервис>.gdns`, `<сервис>.gdnlib` и `lib<сервис>.a`. Пути дескрипторов и архива определяет `GODOT_BIN` в генераторе.

Для каждой библиотеки [генератор](../tools/build.py) читает `Services/<имя>/api.json` и связывает `Service.swift` с [NativeScript](../Bridge/NativeScript.h). [RMBEvents](../Host/RMBEvents.m) передаёт события из хоста. [AdService](../Services/ad_service/Service.swift) возвращает только результат атрибуции. Описание подключения и границы поддержки приведены в [README](../README.md).
