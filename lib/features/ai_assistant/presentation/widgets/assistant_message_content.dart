import 'package:flutter/material.dart';
import 'package:flutter_markdown/flutter_markdown.dart';
import 'package:flutter_math_fork/flutter_math.dart';
import 'package:markdown/markdown.dart' as md;

/// Renders model-generated Markdown and mathematical expressions without
/// modifying the underlying message used for conversation context.
class AssistantMessageContent extends StatelessWidget {
  const AssistantMessageContent({
    super.key,
    required this.text,
    required this.style,
  });

  final String text;
  final TextStyle style;

  static final RegExp _mathDelimiter = RegExp(
    r'\\\(|\\\[|\$\$|\$(?!\s)[^\n$]+\$',
  );

  @override
  Widget build(BuildContext context) {
    if (!_mathDelimiter.hasMatch(text)) return Text(text, style: style);
    return MarkdownBody(
      data: text,
      selectable: true,
      sizedImageBuilder: (image) => Text(image.alt ?? '', style: style),
      styleSheet: MarkdownStyleSheet.fromTheme(Theme.of(context))
          .copyWith(p: style),
      builders: {'latex': _FormulaBuilder(style)},
      extensionSet: md.ExtensionSet(
        [_MathBlockSyntax(), ...md.ExtensionSet.gitHubFlavored.blockSyntaxes],
        [_MathInlineSyntax(), ...md.ExtensionSet.gitHubFlavored.inlineSyntaxes],
      ),
    );
  }
}

class _FormulaBuilder extends MarkdownElementBuilder {
  _FormulaBuilder(this.style);

  final TextStyle style;

  @override
  Widget visitElementAfterWithContext(
    BuildContext context,
    md.Element element,
    TextStyle? preferredStyle,
    TextStyle? parentStyle,
  ) {
    final source = element.textContent;
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Math.tex(
        source,
        mathStyle: element.attributes['MathStyle'] == 'display'
            ? MathStyle.display
            : MathStyle.text,
        textStyle: style,
        onErrorFallback: (_) => Text(source, style: style),
      ),
    );
  }
}

/// An unclosed display delimiter must never consume the rest of the reply.
class _MathBlockSyntax extends md.BlockSyntax {
  @override
  final pattern = RegExp(r'^ {0,3}(\\\[|\$\$)[ \t]*$');

  String _closing(md.BlockParser parser) =>
      parser.current.content.trim() == r'\[' ? r'\]' : r'$$';

  @override
  bool canParse(md.BlockParser parser) {
    if (!super.canParse(parser)) return false;
    final closing = _closing(parser);
    for (var i = 1; ; i++) {
      final line = parser.peek(i)?.content.trim();
      if (line == null || line.isEmpty) return false;
      if (line == closing) return true;
    }
  }

  @override
  md.Node parse(md.BlockParser parser) {
    final closing = _closing(parser);
    final lines = <String>[];
    parser.advance();
    while (parser.current.content.trim() != closing) {
      lines.add(parser.current.content);
      parser.advance();
    }
    parser.advance();
    final formula = md.Element.text('latex', lines.join('\n'));
    formula.attributes['MathStyle'] = 'display';
    return md.Element('p', [formula]);
  }
}

class _MathInlineSyntax extends md.InlineSyntax {
  _MathInlineSyntax()
    : super(
        r'\\\((.+?)\\\)|\\\[(.+?)\\\]|\$\$(.+?)\$\$|\$(?![\s$])([^$\n]+?)(?<!\s)\$(?!\d)',
      );

  @override
  bool onMatch(md.InlineParser parser, Match match) {
    final content =
        match.group(1) ?? match.group(2) ?? match.group(3) ?? match.group(4)!;
    final element = md.Element.text('latex', content);
    element.attributes['MathStyle'] =
        match.group(2) != null || match.group(3) != null ? 'display' : 'text';
    parser.addNode(element);
    return true;
  }
}
