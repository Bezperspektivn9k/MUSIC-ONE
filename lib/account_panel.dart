import 'dart:async';
import 'package:flutter/foundation.dart' show defaultTargetPlatform, TargetPlatform;
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'account_service.dart';

class AccountPanel extends StatefulWidget {
  final String displayName;
  final String bio;
  const AccountPanel({super.key, required this.displayName, required this.bio});
  @override
  State<AccountPanel> createState() => _AccountPanelState();
}

class _AccountPanelState extends State<AccountPanel> {
  final _email = TextEditingController();
  final _password = TextEditingController();
  final _confirmation = TextEditingController();
  StreamSubscription<AuthState>? _authSubscription;
  bool _register = false, _reset = false, _busy = false, _obscure = true;
  String? _message;
  bool _isError = false;

  @override
  void initState() {
    super.initState();
    final client = AccountService.client;
    if (client != null) {
      _authSubscription = client.auth.onAuthStateChange.listen((state) {
        if (state.event == AuthChangeEvent.signedIn && mounted) {
          AccountService.scheduleAutoSync(delay: Duration.zero);
          setState(() => _message = 'Вход выполнен. Автоматическая синхронизация включена.');
        }
      });
    }
  }

  @override
  void dispose() {
    _authSubscription?.cancel();
    _email.dispose(); _password.dispose(); _confirmation.dispose();
    super.dispose();
  }

  void _notify(String value, {bool error = false}) {
    if (!mounted) return;
    setState(() { _message = value; _isError = error; });
  }

  Future<void> _submit() async {
    final email = _email.text.trim(), password = _password.text;
    if (!email.contains('@') || email.length < 5) {
      _notify('Введи корректный адрес электронной почты.', error: true); return;
    }
    if (!_reset && password.length < 8) {
      _notify('Пароль должен содержать не менее 8 символов.', error: true); return;
    }
    if (_register && password != _confirmation.text) {
      _notify('Пароли не совпадают.', error: true); return;
    }
    setState(() { _busy = true; _message = null; });
    try {
      final client = AccountService.client!;
      if (_reset) {
        await AccountService.sendPasswordReset(email);
        _notify('Если адрес зарегистрирован, письмо для сброса пароля отправлено.');
      } else if (_register) {
        final response = await client.auth.signUp(
          email: email, password: password,
          data: {'display_name': widget.displayName, 'bio': widget.bio},
        );
        _notify(response.session == null
            ? 'Аккаунт создан. Проверь почту и подтверди регистрацию.'
            : 'Аккаунт создан. Добро пожаловать в MUSIC ONE!');
      } else {
        await client.auth.signInWithPassword(email: email, password: password);
        _notify('Ты вошёл в MUSIC ONE.');
      }
    } catch (error) {
      _notify(AccountService.friendlyError(error), error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _sync() async {
    setState(() { _busy = true; _message = null; });
    try {
      await AccountService.updatePublicProfile(displayName: widget.displayName, bio: widget.bio);
      final restored = await AccountService.syncLocalData();
      if (!mounted) return;
      _notify(restored
          ? 'Облачные данные загружены. Перезапусти приложение, чтобы обновить все экраны.'
          : 'Локальные данные сохранены в облаке. Их можно загрузить на другом устройстве.');
    } catch (error) {
      if (error is LocalDataMigrationRequiredException) {
        if (!mounted) return;
        final migrate = await showDialog<bool>(
          context: context,
          builder: (dialogContext) => AlertDialog(
            title: const Text('Перенести локальные данные?'),
            content: const Text(
              'На этом устройстве есть данные MUSIC ONE, которые ещё не привязаны к аккаунту. '
              'Если они принадлежат другому человеку или другому аккаунту, выбери «Отмена». '
              'Переносить их можно только если это твоя собственная медиатека.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext, false),
                child: const Text('Отмена'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(dialogContext, true),
                child: const Text('Перенести мои данные'),
              ),
            ],
          ),
        );
        if (!mounted) return;
        if (migrate == true) {
          try {
            await AccountService.claimLocalDataForCurrentUser();
            final restored = await AccountService.syncLocalData();
            if (!mounted) return;
            _notify(restored
                ? 'Облачные данные синхронизированы.'
                : 'Твои локальные данные перенесены в облако.');
          } catch (migrationError) {
            _notify(AccountService.friendlyError(migrationError), error: true);
          }
        } else {
          _notify('Перенос отменён. Данные не отправлялись в этот аккаунт.');
        }
      } else {
        _notify(AccountService.friendlyError(error), error: true);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _signOut() async {
    setState(() => _busy = true);
    try {
      await AccountService.signOut();
      _notify('Вы вышли из аккаунта. Локальная медиатека осталась на устройстве.');
    } catch (error) {
      _notify(AccountService.friendlyError(error), error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _showSetupInfo() async {
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Облачный аккаунт не подключён'),
        content: const Text(
          'В этой Android-сборке не заданы параметры Supabase. Поэтому вход, регистрация и выход пока недоступны. '
          'Чтобы включить аккаунты, нужно пересобрать APK с SUPABASE_URL и SUPABASE_PUBLISHABLE_KEY. '
          'Музыка, избранное и остальные локальные данные продолжат работать.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Понятно'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final user = AccountService.currentUser;
    final configured = AccountService.isAvailable;
    final compact = defaultTargetPlatform == TargetPlatform.android;
    final accent = Theme.of(context).colorScheme.primary;
    return Material(
      color: Colors.transparent,
      child: Container(
      padding: EdgeInsets.all(compact ? 14 : 17),
      decoration: BoxDecoration(
        color: const Color(0xFF171D17), borderRadius: BorderRadius.circular(19),
        border: Border.all(color: accent.withValues(alpha: .17)),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Icon(Icons.cloud_done_rounded, color: accent, size: 22),
          const SizedBox(width: 9),
          const Expanded(child: Text('АККАУНТ И СИНХРОНИЗАЦИЯ',
            style: TextStyle(fontSize: 10, fontWeight: FontWeight.w900, letterSpacing: 1.1))),
          if (user != null) const Icon(Icons.verified_rounded, color: Color(0xFF9EDB72), size: 18),
        ]),
        const SizedBox(height: 9),
        if (!configured) ...[
          Text(
            defaultTargetPlatform == TargetPlatform.android
                ? (AccountService.initializationError == null
                    ? 'Облачный вход не включён в этой Android-сборке. MUSIC ONE продолжает работать локально.'
                    : 'Не удалось подключить облачный аккаунт. Локальный режим продолжает работать.')
                : 'Облачные аккаунты пока не подключены. MUSIC ONE продолжает работать локально.',
            style: const TextStyle(color: Colors.white60, fontSize: 12, height: 1.45),
          ),
          if (AccountService.initializationError != null)
            Text('Ошибка подключения: ${AccountService.initializationError}',
              style: const TextStyle(color: Colors.orangeAccent, fontSize: 11)),
          if (defaultTargetPlatform == TargetPlatform.android) ...[
            const SizedBox(height: 10),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                onPressed: _showSetupInfo,
                icon: const Icon(Icons.account_circle_outlined),
                label: const Text('Подключить аккаунт'),
              ),
            ),
          ],
        ] else if (user == null) ...[
          const Text('Создай аккаунт, чтобы переносить настройки и личную коллекцию между Windows и Android.',
            style: TextStyle(color: Colors.white60, fontSize: 12, height: 1.45)),
          const SizedBox(height: 12),
          TextField(controller: _email, keyboardType: TextInputType.emailAddress,
            autofillHints: const [AutofillHints.email],
            decoration: const InputDecoration(labelText: 'Электронная почта', prefixIcon: Icon(Icons.mail_outline))),
          if (!_reset) ...[
            const SizedBox(height: 9),
            TextField(controller: _password, obscureText: _obscure,
              autofillHints: _register ? const [AutofillHints.newPassword] : const [AutofillHints.password],
              decoration: InputDecoration(labelText: 'Пароль (не менее 8 символов)',
                prefixIcon: const Icon(Icons.lock_outline),
                suffixIcon: IconButton(onPressed: () => setState(() => _obscure = !_obscure),
                  icon: Icon(_obscure ? Icons.visibility_outlined : Icons.visibility_off_outlined))),
            ),
          ],
          if (_register) ...[
            const SizedBox(height: 9),
            TextField(controller: _confirmation, obscureText: true,
              decoration: const InputDecoration(labelText: 'Повтори пароль', prefixIcon: Icon(Icons.lock_reset_rounded))),
          ],
          const SizedBox(height: 12),
          SizedBox(width: double.infinity, child: FilledButton(
            onPressed: _busy ? null : _submit,
            child: _busy ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
              : Text(_reset ? 'Отправить письмо' : _register ? 'Создать аккаунт' : 'Войти'),
          )),
          Wrap(spacing: 8, children: [
            TextButton(onPressed: _busy ? null : () => setState(() {
              _register = !_register; _reset = false; _message = null;
            }), child: Text(_register ? 'Уже есть аккаунт? Войти' : 'Создать аккаунт')),
            if (!_register) TextButton(onPressed: _busy ? null : () => setState(() {
              _reset = !_reset; _message = null;
            }), child: Text(_reset ? 'Назад ко входу' : 'Забыли пароль?')),
          ]),
        ] else ...[
          Text(user.email ?? 'Аккаунт MUSIC ONE',
            style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w800)),
          const SizedBox(height: 4),
          const Text('Синхронизируются избранное, история, плейлисты и настройки. Локальные файлы аватара и баннера остаются на каждом устройстве отдельно.',
            style: TextStyle(color: Colors.white60, fontSize: 11, height: 1.45)),
          const SizedBox(height: 12),
          SizedBox(width: double.infinity, child: FilledButton.icon(
            onPressed: _busy ? null : _sync, icon: const Icon(Icons.sync_rounded),
            label: Text(_busy ? 'Выполняется…' : 'Синхронизировать данные'))),
          Align(alignment: Alignment.centerRight, child: TextButton.icon(
            onPressed: _busy ? null : _signOut,
            icon: const Icon(Icons.logout_rounded, size: 16), label: const Text('Выйти из аккаунта'))),
        ],
        if (_message != null) Padding(padding: const EdgeInsets.only(top: 5),
          child: Text(_message!, style: TextStyle(
            color: _isError ? Colors.orangeAccent : const Color(0xFFB8D99A), fontSize: 11, height: 1.4))),
      ]),
      ),
    );
  }
}
