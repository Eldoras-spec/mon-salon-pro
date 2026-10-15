import 'package:flutter/material.dart';
import '../theme/app_colors.dart';

/// Reusable avatar widget for team members.
/// Shows photo if available, otherwise shows initials with colored background.
class MemberAvatar extends StatelessWidget {
  const MemberAvatar({
    super.key,
    required this.name,
    this.photoUrl,
    this.radius = 20,
    this.fontSize,
    this.backgroundColor,
  });

  final String name;
  final String? photoUrl;
  final double radius;
  final double? fontSize;
  final Color? backgroundColor;

  String get _initials {
    final parts = name.trim().split(RegExp(r'\s+'));
    if (parts.length >= 2) return '${parts[0][0]}${parts[1][0]}'.toUpperCase();
    if (parts.isNotEmpty && parts[0].isNotEmpty) return parts[0][0].toUpperCase();
    return '?';
  }

  @override
  Widget build(BuildContext context) {
    final initials = CircleAvatar(
      radius: radius,
      backgroundColor: backgroundColor ?? AppColors.brand100,
      child: Text(
        _initials,
        style: TextStyle(
          fontSize: fontSize ?? radius * 0.8,
          fontWeight: FontWeight.w600,
          color: AppColors.brand700,
        ),
      ),
    );
    if (photoUrl == null || photoUrl!.isEmpty) return initials;
    // Photo over the initials: if it can't load (offline, deleted, or an
    // external host the browser blocks), the initials stay visible. On the
    // web, images from hosts without CORS are shown with an <img> element.
    return SizedBox(
      width: radius * 2,
      height: radius * 2,
      child: Stack(fit: StackFit.expand, children: [
        initials,
        ClipOval(
          child: Image.network(
            photoUrl!,
            fit: BoxFit.cover,
            webHtmlElementStrategy: WebHtmlElementStrategy.fallback,
            errorBuilder: (_, __, ___) => const SizedBox.shrink(),
          ),
        ),
      ]),
    );
  }
}
