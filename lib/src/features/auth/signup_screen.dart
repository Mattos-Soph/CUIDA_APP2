import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:iconsax/iconsax.dart';
import 'package:cuida_app/src/core/theme/app_colors.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class SignupScreen extends StatefulWidget {
  const SignupScreen({super.key});

  @override
  State<SignupScreen> createState() => _SignupScreenState();
}

class _SignupScreenState extends State<SignupScreen> {
  final _formKey = GlobalKey<FormState>();
  final _passwordController = TextEditingController();

  String? nome;
  String? matricula;
  String? funcao;
  String? cpf;
  DateTime? nascimento;
  int? unidadeSelecionadaId;
  List<Map<String, dynamic>> unidades = [];
  bool _loadingUnidades = true;
  bool _submitting = false;

  @override
  void initState() {
    super.initState();
    _loadUnidades();
  }

  @override
  void dispose() {
    _passwordController.dispose();
    super.dispose();
  }

  String hashPassword(String password) {
    final bytes = utf8.encode(password.trim());
    final digest = sha256.convert(bytes);
    return digest.toString();
  }

  String _formatDate(DateTime d) {
    final y = d.year.toString().padLeft(4, '0');
    final m = d.month.toString().padLeft(2, '0');
    final day = d.day.toString().padLeft(2, '0');
    return '$y-$m-$day';
  }

  Future<void> _loadUnidades() async {
    try {
      final supabase = Supabase.instance.client;
      final res = await supabase.from('unidade').select().order('nome_unidade');
      setState(() {
        unidades = (res as List<dynamic>)
            .map((u) => {'id': u['id_unidade'], 'nome': u['nome_unidade']})
            .toList();
        _loadingUnidades = false;
      });
    } catch (e, st) {
      setState(() => _loadingUnidades = false);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
              content: const Text('Erro ao carregar unidades'),
              backgroundColor: Colors.red.shade600),
        );
      }
      print('Erro carregando unidades: $e\n$st');
    }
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

  String generateStrongPassword({int length = 12}) {
    const lettersLower = 'abcdefghijklmnopqrstuvwxyz';
    const lettersUpper = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ';
    const numbers = '0123456789';
    const symbols = '!@#\$%^&*()-_=+[]{};:,.<>/?';
    final rnd = Random.secure();
    final all = lettersLower + lettersUpper + numbers + symbols;

    final chars = <String>[];
    chars.add(lettersLower[rnd.nextInt(lettersLower.length)]);
    chars.add(lettersUpper[rnd.nextInt(lettersUpper.length)]);
    chars.add(numbers[rnd.nextInt(numbers.length)]);
    chars.add(symbols[rnd.nextInt(symbols.length)]);

    for (int i = chars.length; i < length; i++) {
      chars.add(all[rnd.nextInt(all.length)]);
    }
    chars.shuffle(rnd);
    return chars.join();
  }

  int passwordStrength(String pwd) {
    final s = pwd;
    int score = 0;
    if (s.length >= 8) score++;
    if (RegExp(r'[A-Z]').hasMatch(s)) score++;
    if (RegExp(r'[0-9]').hasMatch(s)) score++;
    if (RegExp(r'[^A-Za-z0-9]').hasMatch(s)) score++;
    return score;
  }

  String strengthLabel(int s) {
    switch (s) {
      case 0:
      case 1:
        return 'Fraca';
      case 2:
        return 'Média';
      case 3:
        return 'Forte';
      case 4:
        return 'Muito forte';
      default:
        return '';
    }
  }

  String? _validatePassword(String? value) {
    final v = (value ?? '').trim();
    if (v.length < 8) return 'Senha fraca: mínimo 8 caracteres';
    if (!RegExp(r'[0-9]').hasMatch(v)) return 'Inclua pelo menos um número';
    if (!RegExp(r'[A-Z]').hasMatch(v))
      return 'Inclua pelo menos uma letra maiúscula';
    return null;
  }

  Future<void> _submitForm() async {
    if (_submitting) return;
    if (!(_formKey.currentState?.validate() ?? false)) return;
    if (nascimento == null || unidadeSelecionadaId == null) {
      if (nascimento == null) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
              content: const Text('Selecione a data de nascimento'),
              backgroundColor: Colors.orange.shade600),
        );
      }
      if (unidadeSelecionadaId == null) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
              content: const Text('Selecione a unidade de saúde'),
              backgroundColor: Colors.orange.shade600),
        );
      }
      return;
    }

    _formKey.currentState!.save();

    final nomeN = (nome ?? '').trim();
    final matriculaN = (matricula ?? '').trim();
    final funcaoN = (funcao ?? '').trim();
    final cpfRaw = (cpf ?? '').trim();
    final cpfN = cpfRaw.replaceAll(RegExp(r'[^0-9]'), '');
    final passwordN = _passwordController.text.trim();

    if (!validateCpf(cpfN)) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
            content: const Text('CPF inválido'),
            backgroundColor: Colors.orange.shade600),
      );
      return;
    }

    setState(() => _submitting = true);
    final supabase = Supabase.instance.client;

    try {
      // checar duplicidade por CPF e matrícula
      final cpfCheck = await supabase
          .from('funcionario')
          .select('id_funcionario')
          .eq('cpf', cpfN)
          .limit(1)
          .maybeSingle();
      if (cpfCheck != null) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
              content: const Text('Este CPF já está cadastrado.'),
              backgroundColor: Colors.orange.shade600),
        );
        setState(() => _submitting = false);
        return;
      }

      final matriculaCheck = await supabase
          .from('funcionario')
          .select('id_funcionario')
          .eq('registro_funcionario', matriculaN)
          .limit(1)
          .maybeSingle();
      if (matriculaCheck != null) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
              content: const Text('Esta matrícula já está cadastrada.'),
              backgroundColor: Colors.orange.shade600),
        );
        setState(() => _submitting = false);
        return;
      }

      final emailFicticio = '$cpfN@cuidaapp.com';
      print('DEBUG signup: emailFicticio = $emailFicticio');

      // 1) tentar signUp
      final authResponse =
          await supabase.auth.signUp(email: emailFicticio, password: passwordN);
      print(
          'DEBUG signUp response: user=${authResponse.user}, session=${authResponse.session}');

      // 2) se signUp não trouxe user, tente signIn imediato (visto que não há verificação por e-mail)
      var user = authResponse.user;
      if (user == null) {
        try {
          final signinResp = await supabase.auth
              .signInWithPassword(email: emailFicticio, password: passwordN);
          print(
              'DEBUG signIn after signUp: user=${signinResp.user}, session=${signinResp.session}');
          user = signinResp.user;
        } catch (e) {
          print('DEBUG signIn after signUp failed: $e');
        }
      }

      // 3) Erro crítico se user ainda for nulo — abortar
      if (user == null || user.id == null) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
              content: const Text('Falha ao criar usuário. Tente novamente.'),
              backgroundColor: Colors.red.shade600),
        );
        setState(() => _submitting = false);
        return;
      }

      // 4) inserir funcionario vinculando ao UID retornado pelo Auth
      final hashed = hashPassword(passwordN);
      final insertData = {
        'id_unidade': unidadeSelecionadaId,
        'nome_completo': nomeN,
        'data_nascimento': _formatDate(nascimento!),
        'cpf': cpfN,
        'registro_funcionario': matriculaN,
        'funcao': funcaoN,
        'senha_hash': hashed,
        'funcionario_uid': user.id,
      };

      print('DEBUG inserting funcionario with uid: ${user.id}');
      final inserted = await supabase
          .from('funcionario')
          .insert(insertData)
          .select('id_funcionario, id_unidade')
          .maybeSingle();

      if (inserted == null)
        throw Exception('Falha ao inserir dados do funcionário.');

      // 5) garantir sessão: se ainda não tiver session, tentar signIn novamente
      try {
        final current = supabase.auth.currentUser;
        print('DEBUG current user after insert: $current');
        if (current == null) {
          await supabase.auth
              .signInWithPassword(email: emailFicticio, password: passwordN);
        }
      } catch (e) {
        print('DEBUG signIn final attempt failed: $e');
      }

      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
            content: const Text('Cadastro realizado e logado com sucesso!'),
            backgroundColor: Colors.green.shade600),
      );

      if (!mounted) return;
      Navigator.of(context).pop();
    } on AuthException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
            content: Text(
                'Erro de autenticação: ${e.message ?? 'verifique os dados'}'),
            backgroundColor: Colors.red.shade600),
      );
      print('AuthException during signup: ${e.message}');
    } catch (e, st) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
            content: Text('Erro no cadastro: ${e.toString()}'),
            backgroundColor: Colors.red.shade600),
      );
      print('Erro no cadastro: $e\n$st');
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  final _cpfFormatter = FilteringTextInputFormatter.digitsOnly;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Cadastro'),
        backgroundColor: AppColors.azulSuave,
      ),
      body: _loadingUnidades
          ? const Center(child: CircularProgressIndicator())
          : SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: Form(
                key: _formKey,
                child: Column(
                  children: [
                    TextFormField(
                      decoration: InputDecoration(
                          labelText: 'Nome completo',
                          prefixIcon:
                              Icon(Iconsax.user, color: AppColors.azulSuave)),
                      onSaved: (v) => nome = v,
                      validator: (v) =>
                          (v ?? '').trim().isEmpty ? 'Campo obrigatório' : null,
                    ),
                    const SizedBox(height: 12),
                    TextFormField(
                      decoration: InputDecoration(
                          labelText: 'Matrícula',
                          prefixIcon: Icon(Iconsax.hashtag,
                              color: AppColors.azulSuave)),
                      onSaved: (v) => matricula = v,
                      validator: (v) =>
                          (v ?? '').trim().isEmpty ? 'Campo obrigatório' : null,
                    ),
                    const SizedBox(height: 12),
                    TextFormField(
                      decoration: InputDecoration(
                          labelText: 'Função',
                          prefixIcon: Icon(Iconsax.briefcase,
                              color: AppColors.azulSuave)),
                      onSaved: (v) => funcao = v,
                      validator: (v) =>
                          (v ?? '').trim().isEmpty ? 'Campo obrigatório' : null,
                    ),
                    const SizedBox(height: 12),
                    TextFormField(
                      decoration: InputDecoration(
                          labelText: 'CPF',
                          prefixIcon:
                              Icon(Iconsax.card, color: AppColors.azulSuave)),
                      inputFormatters: [_cpfFormatter],
                      maxLength: 11,
                      onSaved: (v) => cpf = v,
                      validator: (v) {
                        if (v == null || v.trim().isEmpty)
                          return 'Campo obrigatório';
                        final only = v.trim().replaceAll(RegExp(r'[^0-9]'), '');
                        if (only.length != 11) return 'CPF deve ter 11 dígitos';
                        if (!validateCpf(only)) return 'CPF inválido';
                        return null;
                      },
                      keyboardType: TextInputType.number,
                    ),
                    const SizedBox(height: 12),
                    GestureDetector(
                      onTap: () async {
                        final now = DateTime.now();
                        final picked = await showDatePicker(
                          context: context,
                          initialDate: DateTime(now.year - 25),
                          firstDate: DateTime(1900),
                          lastDate: now,
                        );
                        if (picked != null) setState(() => nascimento = picked);
                      },
                      child: AbsorbPointer(
                        child: TextFormField(
                          decoration: InputDecoration(
                              labelText: 'Data de nascimento',
                              prefixIcon: Icon(Iconsax.calendar,
                                  color: AppColors.azulSuave)),
                          controller: TextEditingController(
                              text: nascimento == null
                                  ? ''
                                  : _formatDate(nascimento!)),
                          validator: (_) =>
                              nascimento == null ? 'Selecione a data' : null,
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    DropdownButtonFormField<int>(
                      value: unidadeSelecionadaId,
                      items: unidades
                          .map((u) => DropdownMenuItem(
                              value: u['id'] as int,
                              child: Text(u['nome'] as String)))
                          .toList(),
                      onChanged: (v) =>
                          setState(() => unidadeSelecionadaId = v),
                      decoration: InputDecoration(
                          labelText: 'Unidade',
                          prefixIcon:
                              Icon(Iconsax.map, color: AppColors.azulSuave)),
                      validator: (_) => unidadeSelecionadaId == null
                          ? 'Selecione a unidade'
                          : null,
                    ),
                    const SizedBox(height: 12),
                    TextFormField(
                      controller: _passwordController,
                      decoration: InputDecoration(
                          labelText: 'Senha',
                          prefixIcon:
                              Icon(Iconsax.lock, color: AppColors.azulSuave)),
                      obscureText: true,
                      validator: _validatePassword,
                      onChanged: (_) => setState(() {}),
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        const Text('Força da senha: '),
                        Text(strengthLabel(
                            passwordStrength(_passwordController.text))),
                        const Spacer(),
                        TextButton(
                          onPressed: () {
                            final generated = generateStrongPassword();
                            _passwordController.text = generated;
                            setState(() {});
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                  content: Text('Senha gerada: $generated'),
                                  backgroundColor: Colors.blue.shade600),
                            );
                          },
                          child: const Text('Gerar senha forte'),
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    ElevatedButton(
                      onPressed: _submitting ? null : _submitForm,
                      style: ElevatedButton.styleFrom(
                          backgroundColor: AppColors.azulSuave,
                          padding: const EdgeInsets.symmetric(
                              horizontal: 40, vertical: 14)),
                      child: _submitting
                          ? const SizedBox(
                              height: 20,
                              width: 20,
                              child: CircularProgressIndicator(
                                  strokeWidth: 2, color: Colors.white))
                          : const Text('Cadastrar',
                              style: TextStyle(fontSize: 16)),
                    ),
                  ],
                ),
              ),
            ),
    );
  }
}
