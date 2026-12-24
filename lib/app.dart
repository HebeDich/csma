import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'state/app_state.dart';
import 'pages/login_page.dart';
import 'pages/home_page.dart';

/// 顶层路由：后端地址已固定，按登录态直接进入登录页或主页
///   - 没有 token        → 登录页
///   - 已登录            → 主页（底部 Tab）
class CustomServiceApp extends StatelessWidget {
  static final GlobalKey<NavigatorState> navigatorKey = GlobalKey<NavigatorState>();

  const CustomServiceApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      navigatorKey: navigatorKey,
      title: '客服工作台',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFF2974FF),
          brightness: Brightness.light,
        ),
        scaffoldBackgroundColor: const Color(0xFFF7F8FA),
      ),
      home: const _Root(),
    );
  }
}

class _Root extends StatelessWidget {
  const _Root();

  @override
  Widget build(BuildContext context) {
    return Consumer<AppState>(
      builder: (ctx, state, _) {
        if (state.token == null || state.token!.isEmpty || state.agent == null) {
          return const LoginPage();
        }
        return const HomePage();
      },
    );
  }
}
