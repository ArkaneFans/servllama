import 'package:flutter/material.dart';
import 'package:servllama/features/agent/models/web_search.dart';
import 'package:servllama/shared/widgets/bundled_svg_asset.dart';

class SearchProviderIcon extends StatelessWidget {
  const SearchProviderIcon({super.key, required this.provider, this.size = 24});

  final WebSearchProvider provider;
  final double size;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: BundledSvgAsset(
      'assets/ai-icons/${provider.name}.svg',
      width: size,
      height: size,
      currentColor: Theme.of(context).colorScheme.onSurface,
    ),
  );
}
