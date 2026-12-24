import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:provider/provider.dart';
import '../config/settings.dart';
import '../state/app_state.dart';

class LoginPage extends StatefulWidget {
  const LoginPage({super.key});

  @override
  State<LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends State<LoginPage> {
  final _u = TextEditingController();
  final _p = TextEditingController();
  final _captchaCtrl = TextEditingController();
  bool _loading = false;
  bool _rememberCredentials = true;
  bool _obscurePassword = true;
  String? _err;
  String? _captchaId;
  String? _captchaSvg;

  @override
  void initState() {
    super.initState();
    _loadSavedCredentials();
  }

  Future<void> _loadSavedCredentials() async {
    final remember = await Settings.getRememberCredentials();
    final savedUser = await Settings.getSavedUsername();
    final savedPass = remember ? await Settings.getSavedPassword() : '';
    if (!mounted) return;
    setState(() {
      _rememberCredentials = remember;
      if (_u.text.isEmpty && savedUser.isNotEmpty) {
        _u.text = savedUser;
      }
      if (_p.text.isEmpty && savedPass.isNotEmpty) {
        _p.text = savedPass;
      }
    });
  }

  @override
  void dispose() {
    _u.dispose();
    _p.dispose();
    _captchaCtrl.dispose();
    super.dispose();
  }

  Future<void> _refreshCaptcha() async {
    if (_loading) return;
    if (_u.text.trim().isEmpty || _p.text.trim().isEmpty) {
      setState(() => _err = '请先输入账号和密码再刷新验证码');
      return;
    }
    await _submit(refreshCaptchaOnly: true);
  }

  Future<void> _submit({bool refreshCaptchaOnly = false}) async {
    if (_loading) return;
    if (_u.text.trim().isEmpty || _p.text.trim().isEmpty) {
      setState(() => _err = refreshCaptchaOnly
          ? '请先输入账号和密码再刷新验证码'
          : '请输入账号和密码');
      return;
    }
    final hasCaptcha = _captchaSvg != null && _captchaSvg!.isNotEmpty;
    final userInputCode = _captchaCtrl.text.trim();
    if (hasCaptcha && !refreshCaptchaOnly && userInputCode.isEmpty) {
      setState(() => _err = '请输入图形验证码');
      return;
    }
    // 刷新验证码时携带必定无效的占位验证码，避免在验证码要求刚过期瞬间误触发直接登录
    final String? reqCaptchaId;
    final String? reqCaptchaCode;
    if (refreshCaptchaOnly) {
      reqCaptchaId = (_captchaId != null && _captchaId!.isNotEmpty)
          ? _captchaId
          : 'refresh';
      reqCaptchaCode = userInputCode == '0000' ? '____' : '0000';
    } else if (hasCaptcha) {
      reqCaptchaId = _captchaId;
      reqCaptchaCode = userInputCode;
    } else {
      reqCaptchaId = null;
      reqCaptchaCode = null;
    }
    setState(() {
      _loading = true;
      _err = null;
    });
    final res = await context.read<AppState>().login(
      _u.text.trim(),
      _p.text,
      captchaId: reqCaptchaId,
      captchaCode: reqCaptchaCode,
    );
    if (!mounted) return;
    final code = res['code'];
    if (code == 0) {
      await Settings.saveLoginCredentials(
        username: _u.text.trim(),
        password: _p.text,
        remember: _rememberCredentials,
      );
      TextInput.finishAutofillContext(shouldSave: true);
      if (!mounted) return;
      setState(() {
        _loading = false;
        _err = null;
        _captchaId = null;
        _captchaSvg = null;
      });
      return;
    }
    final svg = res['captcha_svg']?.toString();
    final cid = res['captcha_id']?.toString();
    setState(() {
      _loading = false;
      if (code == 40106 && svg != null && svg.isNotEmpty) {
        _captchaId = cid;
        _captchaSvg = svg;
        _captchaCtrl.clear();
        _err = refreshCaptchaOnly ? null : (res['msg']?.toString() ?? '请完成图形验证码');
      } else {
        if (svg != null && svg.isNotEmpty) {
          _captchaId = cid;
          _captchaSvg = svg;
          _captchaCtrl.clear();
        }
        _err = res['msg']?.toString() ?? '登录失败';
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final backendUrl = context.watch<AppState>().backendUrl ?? Settings.fixedBackendUrl;
    return Scaffold(
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(horizontal: 28),
          child: AutofillGroup(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const SizedBox(height: 64),
                Text('登 录', style: Theme.of(context).textTheme.headlineMedium),
                const SizedBox(height: 8),
                Text(
                  backendUrl,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(color: Colors.grey),
                ),
                const SizedBox(height: 32),
                TextField(
                  controller: _u,
                  textInputAction: TextInputAction.next,
                  autofillHints: const [AutofillHints.username],
                  decoration: const InputDecoration(
                    labelText: '账号',
                    border: OutlineInputBorder(),
                    prefixIcon: Icon(Icons.person_outline),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _p,
                  obscureText: _obscurePassword,
                  textInputAction: TextInputAction.done,
                  autofillHints: const [AutofillHints.password],
                  decoration: InputDecoration(
                    labelText: '密码',
                    border: const OutlineInputBorder(),
                    prefixIcon: const Icon(Icons.lock_outline),
                    suffixIcon: IconButton(
                      tooltip: _obscurePassword ? '显示密码' : '隐藏密码',
                      icon: Icon(
                        _obscurePassword
                            ? Icons.visibility_outlined
                            : Icons.visibility_off_outlined,
                      ),
                      onPressed: () => setState(() => _obscurePassword = !_obscurePassword),
                    ),
                  ),
                  onSubmitted: (_) => _submit(),
                ),
                const SizedBox(height: 6),
                CheckboxListTile(
                  value: _rememberCredentials,
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  controlAffinity: ListTileControlAffinity.leading,
                  title: const Text('记住账号和密码', style: TextStyle(fontSize: 14)),
                  onChanged: _loading
                      ? null
                      : (v) async {
                          final next = v ?? true;
                          setState(() => _rememberCredentials = next);
                          if (!next) {
                            await Settings.clearSavedPassword();
                          }
                        },
                ),
                if (_captchaSvg != null && _captchaSvg!.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _captchaCtrl,
                          maxLength: 4,
                          decoration: const InputDecoration(
                            labelText: '验证码',
                            counterText: '',
                            border: OutlineInputBorder(),
                            prefixIcon: Icon(Icons.verified_user_outlined),
                          ),
                          onSubmitted: (_) => _submit(),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Tooltip(
                        message: '点击刷新验证码',
                        child: InkWell(
                          onTap: _loading ? null : _refreshCaptcha,
                          borderRadius: BorderRadius.circular(8),
                          child: Container(
                            width: 120,
                            height: 52,
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              color: Colors.white,
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(color: Colors.grey.shade300),
                            ),
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(7),
                              child: SvgPicture.string(
                                _captchaSvg!,
                                width: 118,
                                height: 50,
                                fit: BoxFit.contain,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
                const SizedBox(height: 16),
                if (_err != null)
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: Colors.red.shade50,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(_err!, style: TextStyle(color: Colors.red.shade800)),
                  ),
                const SizedBox(height: 20),
                FilledButton(
                  onPressed: _loading ? null : () => _submit(),
                  child: _loading
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                        )
                      : const Text('登 录'),
                ),
                const SizedBox(height: 24),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
