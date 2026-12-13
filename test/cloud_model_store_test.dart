import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:taskflow/features/ai_cloud/data/cloud_model_store.dart';

void main() {
  test('JSON 中的中文和公式转义正确解码', () {
    const text = r'半角公式：\(\tan(x/2)=\frac{\sin x}{1+\cos x}\)';
    final response = jsonEncode({
      'choices': [
        {
          'message': {'content': text},
        },
      ],
    });
    expect(CloudApiClient.parseResponse(response), text);
  });
  test('云端响应区分结构错误且不暴露响应正文', () {
    expect(
      CloudApiClient.parseResponse(
        '{"choices":[{"message":{"content":"ok"}}]}',
      ),
      'ok',
    );
    for (final pair in <String, String>{
      'not json secret': 'invalid_json',
      '{}': 'missing_choices',
      '{"choices":[{}]}': 'missing_message',
      '{"choices":[{"message":{"content":""}}]}': 'empty_content',
    }.entries) {
      expect(
        () => CloudApiClient.parseResponse(pair.key),
        throwsA(
          isA<CloudResponseFormatException>().having(
            (e) => e.code,
            'code',
            pair.value,
          ),
        ),
      );
    }
  });
  test('服务商按完整域名识别，不凭密钥或相似域名猜测', () {
    expect(
      identifyProvider(Uri.parse('https://api.deepseek.com/v1')),
      'DeepSeek',
    );
    expect(
      identifyProvider(Uri.parse('https://api.deepseek.com.attacker.test/v1')),
      isNull,
    );
    expect(identifyProvider(Uri.parse('https://api.openai.com/v1')), 'OpenAI');
  });
  test('只接受无凭证、无查询参数的 HTTPS 基础地址', () {
    expect(
      validateCloudBase('https://api.example.com/v1').host,
      'api.example.com',
    );
    for (final value in [
      'http://api.example.com',
      'https://u:p@api.example.com',
      'https://api.example.com/v1?key=x',
      'not a url',
    ]) {
      expect(
        () => validateCloudBase(value),
        throwsFormatException,
        reason: value,
      );
    }
  });
}
