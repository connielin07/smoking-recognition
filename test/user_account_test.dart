import 'package:flutter_test/flutter_test.dart';
import 'package:smoking_recognition/user_account.dart';

void main() {
  test('chunks count once and retain collection time bounds', () {
    final result = recordingCollections([
      {
        'session_id': 'second',
        'collection_id': 'recording',
        'account_id': '1',
        'start_unix_s': 1800,
        'end_unix_s': 1900,
      },
      {
        'session_id': 'recording',
        'collection_id': 'recording',
        'account_id': '1',
        'start_unix_s': 0,
        'end_unix_s': 1799,
      },
      {
        'session_id': 'other',
        'account_id': '1',
        'start_unix_s': 2000,
        'end_unix_s': 2010,
      },
    ]);
    expect(result, hasLength(2));
    expect(result.first['start_unix_s'], 0);
    expect(result.first['end_unix_s'], 1900);
  });

  test('collection summaries preserve account boundaries', () {
    expect(
      recordingCollections([
        {'session_id': 'a', 'collection_id': 'same', 'account_id': '1'},
        {'session_id': 'b', 'collection_id': 'same', 'account_id': '2'},
      ]),
      hasLength(2),
    );
  });
}
