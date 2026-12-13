import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:servllama/features/agent/models/web_search.dart';
import 'package:servllama/features/agent/widgets/web_search_receipt.dart';
import 'package:servllama/l10n/generated/app_localizations.dart';

Widget app(Widget child) => MaterialApp(
  locale: const Locale('zh'),
  localizationsDelegates: AppLocalizations.localizationsDelegates,
  supportedLocales: AppLocalizations.supportedLocales,
  home: Scaffold(body: child),
);

void main() {
  testWidgets(
    'search receipts expose source links and fit a narrow large-text screen',
    (tester) async {
      tester.view.physicalSize = const Size(360, 700);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final launches = <MethodCall>[];
      const channel = MethodChannel('plugins.flutter.io/url_launcher');
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
        call,
      ) async {
        launches.add(call);
        return true;
      });
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          channel,
          null,
        ),
      );
      await tester.pumpWidget(
        app(
          MediaQuery(
            data: const MediaQueryData(textScaler: TextScaler.linear(2)),
            child: SingleChildScrollView(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: WebSearchReceipt(
                  payload: {
                    'result': jsonEncode({
                      'provider': 'bing',
                      'items': [
                        const WebSearchItem(
                          title: 'A useful source',
                          url: 'https://docs.example/guide',
                          snippet: 'Source excerpt.',
                        ).toJson(),
                      ],
                    }),
                  },
                ),
              ),
            ),
          ),
        ),
      );
      expect(find.text('搜索来源'), findsOneWidget);
      await tester.tap(find.text('A useful source'));
      await tester.pumpAndSettle();
      expect(launches.single.arguments['url'], 'https://docs.example/guide');
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'blocked and empty search results have distinct localized messages',
    (tester) async {
      await tester.pumpWidget(
        app(const WebSearchReceipt(payload: {'searchFailure': 'challenge'})),
      );
      expect(find.textContaining('要求验证'), findsOneWidget);
      await tester.pumpWidget(
        app(
          WebSearchReceipt(
            payload: {
              'result': jsonEncode({'provider': 'bing', 'items': []}),
            },
          ),
        ),
      );
      expect(find.textContaining('没有匹配的网页结果'), findsOneWidget);
      await tester.pumpWidget(
        app(
          const WebSearchReceipt(
            payload: {'result': 'old or incomplete format'},
          ),
        ),
      );
      expect(tester.takeException(), isNull);
    },
  );
}
