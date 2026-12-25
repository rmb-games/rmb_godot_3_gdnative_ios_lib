# Библиотеки для iOS

Версия GDNative и имена пакетов указаны в [project.json](../project.json).

В поставке каждый сервис занимает отдельную папку `godot/bin/ios/<сервис>/` с файлами `<сервис>.gdns`, `<сервис>.gdnlib` и `lib<сервис>.a`. Пути дескрипторов и архива определяет `GODOT_BIN` в генераторе.

[AppShareDialog](../Services/share/Service.swift) принимает абсолютный путь к изображению в Documents и передаёт его в системное меню iOS. Для отдельной поставки используйте `--library share`. Регистрация для хоста с PCK входит в `host/registration/share.cpp`.

Для каждой библиотеки [генератор](../tools/build.py) читает `Services/<имя>/api.json` и связывает `Service.swift` с [NativeScript](../Bridge/NativeScript.h). [RMBEvents](../Host/RMBEvents.m) передаёт события из хоста. [AdService](../Services/ad_service/Service.swift) возвращает только результат атрибуции. Описание подключения и границы поддержки приведены в [README](../README.md).
