import 'package:flutter/material.dart';
import 'package:cuida_app/src/features/stock/stock_management_screen.dart';
import 'package:cuida_app/src/features/map/map_screen.dart';
import 'package:cuida_app/src/features/documents/documents_screen.dart';
import 'package:cuida_app/src/features/dashboard/dashboard_screen.dart';
import 'package:cuida_app/src/core/theme/app_colors.dart';
import 'package:iconsax/iconsax.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:intl/intl.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  int estoqueTotal = 0;
  int itensAlerta = 0;

  int? unidadeId;
  String? unidadeNome;
  bool _loadingUnidade = true;
  bool _loadingDashboard = true;

  final Color primaryColor = Colors.blue.shade700;
  final Color warningColor = Colors.orange.shade700;
  final Color successColor = Colors.green.shade600;

  @override
  void initState() {
    super.initState();
    Intl.defaultLocale =
        'pt_BR'; // Necessário para formatação de data/hora no Flutter
    _initHome();
  }

  Future<void> _initHome() async {
    setState(() {
      _loadingUnidade = true;
      _loadingDashboard = true;
    });
    try {
      await _resolveUnidadeFromUser();
    } catch (_) {
      unidadeId = null;
      unidadeNome = null;
    } finally {
      if (mounted) setState(() => _loadingUnidade = false);
    }
    await _loadDashboardData();
  }

  // SIMPLIFICADO: Busca unidade apenas na tabela FUNCIONARIO
  Future<void> _resolveUnidadeFromUser() async {
    final supabase = Supabase.instance.client;
    final uid = supabase.auth.currentUser?.id;
    if (uid == null) return;

    try {
      final funcionarioRow = await supabase
          .from('funcionario')
          .select('id_unidade')
          .eq('funcionario_uid', uid)
          .maybeSingle();

      final unidadeIdFromFunc = funcionarioRow?['id_unidade'] as int?;

      if (unidadeIdFromFunc != null) {
        unidadeId = unidadeIdFromFunc;
        final urow = await supabase
            .from('unidade')
            .select('nome_unidade')
            .eq('id_unidade', unidadeIdFromFunc)
            .maybeSingle();
        unidadeNome = urow?['nome_unidade']?.toString();
        return;
      }
    } catch (e) {
      print('Erro ao buscar unidade do funcionário: $e');
    }

    unidadeId = null;
    unidadeNome = null;
  }

  Future<void> _loadDashboardData() async {
    setState(() => _loadingDashboard = true);
    final supabase = Supabase.instance.client;
    final curUnidade = unidadeId;

    if (curUnidade == null) {
      if (mounted) setState(() => _loadingDashboard = false);
      return;
    }

    try {
      // 1. Consulta o estoque da unidade, incluindo a relação com lote
      final response = await supabase
          .from('estoque')
          .select('quantidade, id_lote, lote(data_vencimento)')
          .eq('id_unidade', curUnidade);

      final data = response as List<dynamic>? ?? [];

      int total = 0;
      int alerta = 0;
      final now = DateTime.now();
      // Define o limite de validade próxima (ex: 30 dias)
      final limiteValidade = now.add(const Duration(days: 30));

      for (var item in data) {
        final quantidade = item['quantidade'] ?? 0;
        final quantidadeInt = (quantidade as num).toInt();
        total += quantidadeInt;

        bool emAlerta = false;

        // Regra 1: Estoque Baixo (abaixo de 30 unidades)
        if (quantidadeInt < 30 && quantidadeInt > 0) {
          emAlerta = true;
        }

        // Regra 2: Validade Próxima ou Expirada
        final validadeData = item['lote'] as Map<String, dynamic>?;
        if (validadeData != null && validadeData['data_vencimento'] != null) {
          final validadeStr = validadeData['data_vencimento'].toString();
          final validade = DateTime.tryParse(validadeStr);

          if (validade != null && validade.isBefore(limiteValidade)) {
            emAlerta = true;
          }
        }

        if (emAlerta) {
          itensAlerta++;
        }
      }

      if (mounted) {
        setState(() {
          estoqueTotal = total;
          itensAlerta = alerta;
        });
      }
    } catch (e) {
      print('ERRO ao carregar dados do Dashboard: $e');
      if (mounted) {
        setState(() {
          estoqueTotal = 0;
          itensAlerta = 0;
        });
      }
    } finally {
      if (mounted) setState(() => _loadingDashboard = false);
    }
  }

  Future<void> _selectUnidadeManual() async {
    final supabase = Supabase.instance.client;
    final unidadesRes =
        await supabase.from('unidade').select('id_unidade,nome_unidade');
    final rows =
        (unidadesRes as List<dynamic>? ?? []).cast<Map<String, dynamic>>();
    int? selected = unidadeId;

    await showDialog(
      context: context,
      builder: (ctx) {
        return StatefulBuilder(builder: (ctx2, setStateDialog) {
          return AlertDialog(
            title: const Text('Selecione a unidade',
                style: TextStyle(fontWeight: FontWeight.bold)),
            content: SizedBox(
              width: double.maxFinite,
              child: rows.isEmpty
                  ? const Text('Nenhuma unidade disponível')
                  : ListView.builder(
                      shrinkWrap: true,
                      itemCount: rows.length,
                      itemBuilder: (_, i) {
                        final r = rows[i];
                        final id = r['id_unidade'] as int;
                        final name = r['nome_unidade']?.toString() ?? 'Unidade';
                        return RadioListTile<int>(
                          title: Text(name),
                          value: id,
                          groupValue: selected,
                          onChanged: (v) => setStateDialog(() => selected = v),
                        );
                      },
                    ),
            ),
            actions: [
              TextButton(
                  onPressed: () => Navigator.pop(ctx2),
                  child: const Text('Cancelar')),
              ElevatedButton(
                onPressed: selected == null
                    ? null
                    : () async {
                        final sel = selected!;

                        // Atualização no perfil (para fins de persistência)
                        final uid = supabase.auth.currentUser?.id;
                        if (uid != null) {
                          try {
                            await supabase
                                .from(
                                    'funcionario') // Assumindo que funcionario é a fonte única
                                .update({'id_unidade': sel}).eq(
                                    'funcionario_uid', uid);
                          } catch (e) {
                            print(
                                'Erro ao atualizar unidade do funcionário: $e');
                          }
                        }

                        unidadeId = sel;
                        final urow = await supabase
                            .from('unidade')
                            .select('nome_unidade')
                            .eq('id_unidade', sel)
                            .maybeSingle();
                        unidadeNome = urow?['nome_unidade']?.toString();
                        Navigator.pop(ctx2);
                        await _loadDashboardData(); // Recarrega os dados com a nova unidade
                      },
                child: const Text('Confirmar'),
              ),
            ],
          );
        });
      },
    );
  }

  // NOVO WIDGET: Card de Estatísticas Dinâmico
  Widget _buildStatCard({
    required BuildContext context,
    required String title,
    required String value,
    String? subtitle,
    required IconData icon,
    required Color color,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(16),
      child: Card(
        elevation: 6,
        margin: const EdgeInsets.only(bottom: 20),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        child: Container(
          decoration: BoxDecoration(
            color: color,
            borderRadius: BorderRadius.circular(16),
            gradient: LinearGradient(
              colors: [color.withOpacity(0.9), color.withOpacity(0.7)],
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
            ),
          ),
          child: Padding(
            padding: const EdgeInsets.all(24.0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    CircleAvatar(
                      backgroundColor: Colors.white.withOpacity(0.3),
                      radius: 20,
                      child: Icon(icon, size: 24, color: Colors.white),
                    ),
                    Icon(Icons.arrow_forward_ios_rounded,
                        color: Colors.white.withOpacity(0.7), size: 16),
                  ],
                ),
                const SizedBox(height: 18),
                Text(value,
                    style: const TextStyle(
                        color: Colors.white,
                        fontSize: 32,
                        fontWeight: FontWeight.w900)),
                const SizedBox(height: 4),
                Text(title,
                    style: TextStyle(
                        color: Colors.white.withOpacity(0.8),
                        fontSize: 16,
                        fontWeight: FontWeight.w600)),
                if (subtitle != null)
                  Text(subtitle,
                      style: TextStyle(
                          color: Colors.white.withOpacity(0.7), fontSize: 12)),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildHomeDashboard(BuildContext context) {
    if (_loadingDashboard) {
      return const Center(child: CircularProgressIndicator());
    }

    // Verifica se a unidade está definida
    if (unidadeId == null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24.0),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Iconsax.building_4,
                  size: 72, color: primaryColor.withOpacity(0.5)),
              const SizedBox(height: 16),
              const Text('Unidade de Saúde Indefinida',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
              const SizedBox(height: 8),
              const Text(
                  'Por favor, selecione ou defina a unidade de saúde à qual você pertence para visualizar o dashboard e gerenciar o estoque.',
                  textAlign: TextAlign.center),
              const SizedBox(height: 16),
              ElevatedButton.icon(
                  onPressed: _selectUnidadeManual,
                  icon: const Icon(Iconsax.setting_2),
                  label: const Text('Definir Unidade'),
                  style: ElevatedButton.styleFrom(
                      backgroundColor: primaryColor,
                      foregroundColor: Colors.white)),
            ],
          ),
        ),
      );
    }

    return SingleChildScrollView(
      padding: const EdgeInsets.symmetric(horizontal: 20.0, vertical: 24.0),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        // CABEÇALHO
        Text('Bem-vindo!',
            style: Theme.of(context)
                .textTheme
                .headlineSmall
                ?.copyWith(fontWeight: FontWeight.bold, color: primaryColor)),

        Text('Unidade Ativa: ${unidadeNome ?? 'ID $unidadeId'}',
            style: TextStyle(color: Colors.grey[700], fontSize: 16)),
        const SizedBox(height: 20),

        // CARDS DE ESTATÍSTICA

        // 1. ESTOQUE TOTAL
        _buildStatCard(
          context: context,
          title: 'Total de Unidades em Estoque',
          value: '$estoqueTotal un.',
          icon: Iconsax.box,
          color: successColor,
          onTap: () {
            // AÇÃO: Navega para a aba de Estoque (índice 1)
            DefaultTabController.of(context).animateTo(1);
          },
        ),

        // 2. ITENS EM ALERTA
        _buildStatCard(
          context: context,
          title: 'Medicamentos em Alerta',
          value: '$itensAlerta Lotes/Itens',
          subtitle: 'Estoque baixo (<30) ou validade próxima (<30 dias)',
          icon: Iconsax.warning_2,
          color: itensAlerta > 0
              ? warningColor
              : Colors.green.shade400, // Cor dinâmica
          onTap: () {
            // AÇÃO: Navega para a aba de Estoque (índice 1)
            DefaultTabController.of(context).animateTo(1);
          },
        ),

        // 3. ANÁLISE DE DADOS (DASHBOARD)
        _buildStatCard(
          context: context,
          title: 'Análise de Dados',
          value: 'Verificar Desempenho',
          subtitle: 'Acesse gráficos e relatórios detalhados.',
          icon: Iconsax.graph,
          color: Colors.purple.shade500,
          onTap: () {
            // AÇÃO: Abre a tela do Dashboard (fora do TabBar)
            Navigator.push(
                context,
                MaterialPageRoute(
                    builder: (context) => const DashboardScreen()));
          },
        ),

        // 4. ATALHO PARA MAPA/ENTREGAS
        _buildStatCard(
          context: context,
          title: 'Entregas Pendentes',
          value: 'Abrir Mapa',
          subtitle: 'Verifique agendamentos e histórico de entregas.',
          icon: Iconsax.map_1,
          color: primaryColor,
          onTap: () {
            // AÇÃO: Navega para a aba de Mapa (índice 2)
            DefaultTabController.of(context).animateTo(2);
          },
        ),

        const SizedBox(height: 30),

        // Botão de Forçar Atualização
        Center(
          child: OutlinedButton.icon(
            onPressed: _loadDashboardData,
            icon: const Icon(Iconsax.refresh),
            label: const Text('Atualizar Estatísticas'),
            style: OutlinedButton.styleFrom(
              foregroundColor: primaryColor,
              side: BorderSide(color: primaryColor),
            ),
          ),
        )
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 4,
      child: Scaffold(
        backgroundColor: Colors.grey[100],
        appBar: AppBar(
          automaticallyImplyLeading: false,
          title: const Text('Painel CUIDA',
              style: TextStyle(fontWeight: FontWeight.bold)),
          backgroundColor: Colors.white,
          elevation: 1,
          actions: [
            if (!_loadingUnidade && unidadeNome != null)
              Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: Center(
                      child: Text(unidadeNome!,
                          style: TextStyle(
                              color:
                                  primaryColor)))), // Mostra o nome da unidade ativa
            IconButton(
              icon: const Icon(Iconsax.logout, color: Colors.black54),
              onPressed: () async {
                await Supabase.instance.client.auth.signOut();
                Navigator.of(context).popUntil((route) => route.isFirst);
              },
            ),
          ],
          bottom: TabBar(
            labelColor: primaryColor,
            unselectedLabelColor: Colors.grey,
            indicatorColor: primaryColor,
            indicatorWeight: 3,
            tabs: const [
              Tab(icon: Icon(Iconsax.home_2), text: 'Início'),
              Tab(icon: Icon(Iconsax.box), text: 'Estoque'),
              Tab(icon: Icon(Iconsax.map_1), text: 'Mapa'),
              Tab(icon: Icon(Iconsax.document_1), text: 'Docs'),
            ],
          ),
        ),
        body: TabBarView(
          children: [
            _buildHomeDashboard(context),
            const StockManagementScreen(),
            const MapScreen(),
            const DocumentsScreen(),
          ],
        ),
        // Removido Floating Action Button desnecessário, o botão de refresh está no Dashboard
      ),
    );
  }
}
