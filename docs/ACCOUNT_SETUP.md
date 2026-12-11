# MUSIC ONE — аккаунты и облачная синхронизация

## Подключение бесплатного Supabase

1. Создай проект на https://supabase.com/dashboard.
2. В Project Settings → API скопируй Project URL и Publishable key. Не используй service_role или secret key в клиентском приложении.
3. В SQL Editor выполни весь файл supabase/user_data.sql.
4. В Authentication → Providers проверь, что Email включён. Для подтверждения регистрации оставь Confirm email включённым.
5. Настрой SMTP для production, если стандартного почтового лимита недостаточно.

## Запуск Windows

```powershell
cd C:\music_one
flutter pub get
flutter run -d windows --dart-define=SUPABASE_URL=https://YOUR_PROJECT.supabase.co --dart-define=SUPABASE_PUBLISHABLE_KEY=YOUR_PUBLISHABLE_KEY
```

## Запуск Android

```powershell
flutter run -d android --dart-define=SUPABASE_URL=https://YOUR_PROJECT.supabase.co --dart-define=SUPABASE_PUBLISHABLE_KEY=YOUR_PUBLISHABLE_KEY
```

Для релизной сборки передавай те же два dart-define в flutter build windows или flutter build apk.

## Синхронизация

- На первом устройстве локальные настройки, избранное, чёрный список, история и плейлисты загружаются в облако.
- На следующем устройстве существующая облачная копия загружается на устройство.
- Row Level Security разрешает читать и менять только собственную строку пользователя.
- Локальные пути файлов аватара и баннера исключены: эти файлы остаются на конкретном устройстве.
- Синхронизация запускается вручную из профиля, чтобы не перезаписывать данные незаметно.
- Если облачная копия уже существует, она загружается поверх совпадающих локальных настроек. Сначала сохрани нужные данные с основного устройства.

## Локальный режим

Если SUPABASE_URL и SUPABASE_PUBLISHABLE_KEY не переданы, приложение запускается без аккаунта и продолжает работать локально.
