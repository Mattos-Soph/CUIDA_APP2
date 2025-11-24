import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:iconsax/iconsax.dart';
import 'package:cuida_app/src/core/theme/app_colors.dart';
import 'package:cuida_app/src/features/home/home_screen.dart';
import 'package:cuida_app/src/features/auth/signup_screen.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final _formKey = GlobalKey<FormState>();
  final _cpfController = TextEditingController();
  final _passwordController = TextEditingController();
  bool _loggingIn = false;

  final _cpfFormatter = FilteringTextInputFormatter.digitsOnly;

  @override
  void dispose() {
    _cpfController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  bool validateCpf(String input) {
    final cpfOnly = input.replaceAll(RegExp(r'[^0-9]'), '');
    if (cpfOnly.length != 11) return false;
    if (RegExp(r'^(\d)\1*$').hasMatch(cpfOnly)) return false;

    final digits = cpfOnly.split('').map(int.parse).toList();

    int sum1 = 0;
    for (int i = 0; i < 9; i++) sum1 += digits[i] * (10 - i);
    int mod1 = (sum1 * 10) % 11;
    if (mod1 == 10) mod1 = 0;
    if (mod1 != digits[9]) return false;

    int sum2 = 0;
    for (int i = 0; i < 10; i++) sum2 += digits[i] * (11 - i);
    int mod2 = (sum2 * 10) % 11;
    if (mod2 == 10) mod2 = 0;
    if (mod2 != digits[10]) return false;

    return true;
  }

  Future<void> _login() async {
    if (_loggingIn) return;
    if (!(_formKey.currentState?.validate() ?? false)) return;

    final cpfRaw = _cpfController.text.trim();
    final cpfOnly = cpfRaw.replaceAll(RegExp(r'[^0-9]'), '');

    if (!validateCpf(cpfOnly)) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
            content: const Text('CPF inválido'),
            backgroundColor: Colors.orange.shade600),
      );
      return;
    }

    setState(() => _loggingIn = true);
    final supabase = Supabase.instance.client;

    try {
      final emailFicticio = '$cpfOnly@cuidaapp.com';
      final password = _passwordController.text.trim();

      print('Tentando login com email: $emailFicticio'); // debug

      final response = await supabase.auth
          .signInWithPassword(email: emailFicticio, password: password);

      // Dependendo da versão do SDK, response pode conter session e user
      final user = response.user;
      final session = response.session;

      print('login response user: $user, session: $session'); // debug

      if (user == null) {
        // Possível motivo: usuário não confirmado por e-mail ou credenciais inválidas
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
              content: const Text(
                  'Falha no login: credenciais inválidas ou e‑mail não confirmado'),
              backgroundColor: Colors.red.shade600),
        );
        return;
      }

      // Busca o funcionario vinculado ao uid do user
      final funcionarioData = await supabase
          .from('funcionario')
          .select('id_unidade, id_funcionario')
          .eq('funcionario_uid', user.id)
          .maybeSingle();

      if (funcionarioData == null) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
              content: const Text(
                  'Usuário autenticado, mas sem vínculo em funcionario. Contate o administrador.'),
              backgroundColor: Colors.orange.shade700),
        );
        return;
      }

      // Sucesso: redirecionar para a Home
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
            content: const Text('Login realizado com sucesso!'),
            backgroundColor: Colors.green.shade600),
      );

      if (!mounted) return;
      Navigator.of(context).pushAndRemoveUntil(
          MaterialPageRoute(builder: (_) => const HomeScreen()),
          (route) => false);
    } on AuthException catch (e) {
      if (!mounted) return;
      // Mensagem real do SDK quando disponível
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
            content: Text(
                'Erro de autenticação: ${e.message ?? 'credenciais inválidas'}'),
            backgroundColor: Colors.red.shade600),
      );
      print('AuthException on login: ${e.message}');
    } catch (e, st) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
            content: Text('Erro ao fazer login: ${e.toString()}'),
            backgroundColor: Colors.red.shade600),
      );
      print('Erro no login: $e\n$st');
    } finally {
      if (mounted) setState(() => _loggingIn = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Container(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
              colors: [Color(0xFF3A7BD5), Color(0xFF00d2ff)],
              begin: Alignment.topLeft,
              end: Alignment.bottomRight),
        ),
        child: Center(
          child: Card(
            elevation: 8,
            margin: const EdgeInsets.all(24),
            shape:
                RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
            child: Padding(
              padding: const EdgeInsets.all(24.0),
              child: SingleChildScrollView(
                child: Form(
                  key: _formKey,
                  child: Column(
                    children: [
                      const Text('Login',
                          style: TextStyle(
                              fontSize: 28,
                              fontWeight: FontWeight.bold,
                              color: Colors.black87)),
                      const SizedBox(height: 24),
                      TextFormField(
                        controller: _cpfController,
                        decoration: InputDecoration(
                            labelText: 'CPF',
                            prefixIcon:
                                Icon(Iconsax.card, color: AppColors.azulSuave),
                            border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(12))),
                        keyboardType: TextInputType.number,
                        inputFormatters: [_cpfFormatter],
                        maxLength: 11,
                        validator: (v) {
                          if (v == null || v.trim().isEmpty)
                            return 'Campo obrigatório';
                          final only =
                              v.trim().replaceAll(RegExp(r'[^0-9]'), '');
                          if (only.length != 11)
                            return 'CPF deve ter 11 dígitos';
                          if (!validateCpf(only)) return 'CPF inválido';
                          return null;
                        },
                      ),
                      const SizedBox(height: 16),
                      TextFormField(
                        controller: _passwordController,
                        obscureText: true,
                        decoration: InputDecoration(
                            labelText: 'Senha',
                            prefixIcon:
                                Icon(Iconsax.lock, color: AppColors.azulSuave),
                            border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(12))),
                        validator: (v) => (v ?? '').trim().isEmpty
                            ? 'Campo obrigatório'
                            : null,
                      ),
                      const SizedBox(height: 16),
                      ElevatedButton(
                        style: ElevatedButton.styleFrom(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 80, vertical: 16),
                            shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(30)),
                            backgroundColor: AppColors.azulSuave),
                        onPressed: _loggingIn ? null : _login,
                        child: _loggingIn
                            ? const SizedBox(
                                height: 20,
                                width: 20,
                                child: CircularProgressIndicator(
                                    strokeWidth: 2, color: Colors.white))
                            : const Text('Entrar',
                                style: TextStyle(fontSize: 18)),
                      ),
                      const SizedBox(height: 16),
                      Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            const Text('Não tem conta?'),
                            TextButton(
                                onPressed: () => Navigator.push(
                                    context,
                                    MaterialPageRoute(
                                        builder: (context) =>
                                            const SignupScreen())),
                                child: const Text('Cadastre-se'))
                          ]),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
