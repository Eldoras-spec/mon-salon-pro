import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';

import '../services/app_localizations.dart';
import '../theme/app_colors.dart';
import '../theme/app_theme.dart';
import 'ds/responsive.dart';
import 'ds/ui.dart';

/// Localized fallback message used when the owner copies / shares the code
/// manually (e.g. n8n was down). The auto-send path uses the i18n message
/// stored on the Cloud Functions side. `{code}` is replaced with the code.
String employeeCodeShareMessage(BuildContext context, String code) {
  final l = AppLocalizations.of(context);
  return (l?.tr('emp_code_share_message') ??
          'Voici votre code pour vous connecter à Mon Salon Pro en tant qu\'employé :\n\n{code}\n\nOuvrez l\'application, choisissez "Je suis un employé" et entrez ce code.')
      .replaceAll('{code}', code);
}

/// Bottom sheet (centered dialog on tablet) that shows the employee login
/// code. The code is auto-sent to the employee's WhatsApp by the Cloud
/// Function (`generateEmployeeLoginCode`) via the n8n WhatsApp server — the
/// owner doesn't need to do anything else.
///
/// Copy / Regenerate buttons remain as fallback if the auto-send fails
/// (n8n down, invalid number, etc.).
///
/// [initialCode] is a legacy code from `teamMembers/{memberId}.loginCode`.
/// If null, the code is read from the owner-only private subdoc, or
/// generated when the member has none yet.
/// [employeeWhatsapp] is the E.164 WhatsApp number the CF will send to.
Future<void> showEmployeeCodeSheet({
  required BuildContext context,
  required String salonId,
  required String memberId,
  required String memberName,
  String? initialCode,
  String? employeeWhatsapp,
}) {
  final sheet = _EmployeeCodeSheet(
    salonId: salonId,
    memberId: memberId,
    memberName: memberName,
    initialCode: initialCode,
    employeeWhatsapp: employeeWhatsapp,
  );
  // Tablet: centered dialog instead of a full-width bottom sheet.
  if (isTablet(context)) {
    return showDialog<void>(
      context: context,
      builder: (ctx) => Dialog(
        insetPadding: const EdgeInsets.all(24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 480),
          child: SingleChildScrollView(child: sheet),
        ),
      ),
    );
  }
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (ctx) => sheet,
  );
}

class _EmployeeCodeSheet extends StatefulWidget {
  const _EmployeeCodeSheet({
    required this.salonId,
    required this.memberId,
    required this.memberName,
    this.initialCode,
    this.employeeWhatsapp,
  });
  final String salonId;
  final String memberId;
  final String memberName;
  final String? initialCode;
  final String? employeeWhatsapp;

  @override
  State<_EmployeeCodeSheet> createState() => _EmployeeCodeSheetState();
}

class _EmployeeCodeSheetState extends State<_EmployeeCodeSheet> {
  String? _code;
  bool _loading = false;
  bool? _waSent; // null = unknown, true = sent, false = failed/no number

  @override
  void initState() {
    super.initState();
    _code = widget.initialCode;
    if (_code == null || _code!.isEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _loadOrGenerate());
    }
  }

  // The code now lives in an owner-only private subdoc (it used to sit on
  // the publicly readable team member doc). Read it there first; only
  // generate when the member has no code yet — generating would revoke the
  // code the employee is currently using.
  Future<void> _loadOrGenerate() async {
    setState(() => _loading = true);
    try {
      final snap = await FirebaseFirestore.instance
          .collection('salons')
          .doc(widget.salonId)
          .collection('teamMembers')
          .doc(widget.memberId)
          .collection('private')
          .doc('credentials')
          .get();
      final code = snap.data()?['loginCode'] as String?;
      if (!mounted) return;
      if (code != null && code.isNotEmpty) {
        setState(() {
          _code = code;
          _loading = false;
        });
        return;
      }
    } catch (_) {
      // Rules not deployed yet / offline: fall through to generation.
    }
    if (!mounted) return;
    setState(() => _loading = false);
    await _generate();
  }

  Future<void> _generate() async {
    setState(() => _loading = true);
    try {
      final res = await FirebaseFunctions.instance
          .httpsCallable('generateEmployeeLoginCode')
          .call<Map<String, dynamic>>({
        'salonId': widget.salonId,
        'memberId': widget.memberId,
        if ((widget.employeeWhatsapp ?? '').isNotEmpty)
          'employeeWhatsapp': widget.employeeWhatsapp,
      });
      if (!mounted) return;
      final data = res.data;
      setState(() {
        _code = data['code'] as String?;
        _waSent = data['waSent'] as bool?;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _loading = false);
      final l = AppLocalizations.of(context);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(l?.tr('emp_code_generate_error') ?? 'Impossible de générer le code'),
        backgroundColor: AppColors.redFg,
      ));
    }
  }

  Future<void> _copy() async {
    if (_code == null) return;
    await Clipboard.setData(ClipboardData(text: _code!));
    if (!mounted) return;
    final l = AppLocalizations.of(context);
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(l?.tr('emp_code_copied') ?? 'Code copié'),
      behavior: SnackBarBehavior.floating,
    ));
  }

  Future<void> _regenerate() async {
    final l = AppLocalizations.of(context);
    final confirm = await showConfirm(
      context,
      icon: Icons.refresh_rounded,
      title: l?.tr('emp_code_regen_title') ?? 'Régénérer le code ?',
      text: l?.tr('emp_code_regen_body') ??
          'L\'ancien code ne fonctionnera plus. L\'employé devra utiliser le nouveau code pour se reconnecter.',
      confirm: l?.tr('emp_code_regen_confirm') ?? 'Régénérer',
      cancel: l?.tr('cancel') ?? 'Annuler',
    );
    if (confirm) await _generate();
  }

  Widget _buildSendStatus() {
    final l = AppLocalizations.of(context);
    final hasNumber = (widget.employeeWhatsapp ?? '').isNotEmpty;
    if (!hasNumber || _waSent == null || _loading) return const SizedBox.shrink();

    final ok = _waSent == true;
    final text = ok
        ? (l?.tr('emp_code_wa_auto_sent') ?? 'Code envoyé automatiquement sur WhatsApp')
        : (l?.tr('emp_code_wa_auto_failed') ?? 'Envoi WhatsApp échoué — partagez le code manuellement');
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: InfoBox(
        icon: ok ? Icons.check_rounded : Icons.error_outline_rounded,
        bg: ok ? AppColors.greenLight : AppColors.redBg,
        fg: ok ? AppColors.greenOk : AppColors.redFg,
        text: text,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return Padding(
      padding: EdgeInsets.only(
        left: 22,
        right: 22,
        top: isTablet(context) ? 22 : 0,
        bottom: MediaQuery.of(context).viewInsets.bottom + 24,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  l?.tr('emp_code_title') ?? 'Code de connexion',
                  style: AppText.title(23),
                ),
              ),
              RoundIconButton(
                icon: Icons.close_rounded,
                bg: AppColors.beige,
                size: 40,
                onTap: () => Navigator.of(context).pop(),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            '${l?.tr('emp_code_for') ?? 'Pour'} ${widget.memberName}',
            style: AppText.body(14, w: FontWeight.w600, c: AppColors.textMuted),
          ),
          const SizedBox(height: 14),

          // Code display
          Container(
            padding: const EdgeInsets.symmetric(vertical: 22, horizontal: 16),
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: AppColors.cream,
              borderRadius: BorderRadius.circular(AppRadius.card),
              border: Border.all(color: AppColors.border),
            ),
            child: _loading
                ? const SizedBox(
                    height: 40,
                    width: 40,
                    child: Padding(
                      padding: EdgeInsets.all(4),
                      child: CircularProgressIndicator(
                        strokeWidth: 2.4,
                        color: AppColors.green,
                      ),
                    ),
                  )
                : FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      _code ?? '----',
                      style: GoogleFonts.robotoMono(
                        fontSize: 34,
                        fontWeight: FontWeight.w700,
                        color: AppColors.greenDark,
                        letterSpacing: 5,
                      ),
                    ),
                  ),
          ),
          const SizedBox(height: 12),

          _buildSendStatus(),

          Text(
            l?.tr('emp_code_help') ?? 'Le code est envoyé automatiquement à votre employé sur WhatsApp. Vous pouvez aussi le copier ou le partager si besoin.',
            textAlign: TextAlign.center,
            style: AppText.body(12.5, c: AppColors.textMuted, h: 1.5),
          ),
          const SizedBox(height: 16),

          Row(
            children: [
              Expanded(
                child: PrimaryButton(
                  l?.tr('emp_code_copy') ?? 'Copier',
                  icon: Icons.copy_rounded,
                  height: 48,
                  onTap: _code == null ? null : _copy,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: SoftButton(
                  l?.tr('emp_code_close') ?? 'Fermer',
                  onTap: () => Navigator.of(context).pop(),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Center(
            child: LinkText(
              l?.tr('emp_code_regenerate') ?? 'Régénérer un nouveau code',
              color: _loading ? AppColors.textDisabled : AppColors.green,
              onTap: _loading ? null : _regenerate,
            ),
          ),
        ],
      ),
    );
  }
}
