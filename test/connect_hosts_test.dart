import 'package:flutter_test/flutter_test.dart';

import 'package:crocuta/services/connect.dart';

void main() {
  test('home network addresses first, link-local ones last', () {
    // How the Mac announces itself with the iPhone cable plugged in: the
    // link-local address came first and the connection timed out.
    final hosts = connectHosts([
      '169.254.12.76',
      '127.0.0.1',
      'fe80::1',
      '192.168.0.81',
    ], 'MacBook-Pro-di-Alex-2.local.');
    expect(hosts.first, '192.168.0.81');
    expect(hosts, isNot(contains('127.0.0.1')));
    expect(hosts.indexOf('169.254.12.76'), greaterThan(0));
    expect(hosts.last, 'MacBook-Pro-di-Alex-2.local.');
  });

  test('private networks are all "home", duplicates disappear', () {
    final hosts = connectHosts([
      '100.64.0.2',
      '172.20.1.5',
      '10.0.0.7',
      '10.0.0.7',
    ], null);
    expect(hosts.take(2), containsAll(['172.20.1.5', '10.0.0.7']));
    expect(hosts.last, '100.64.0.2');
    expect(hosts.length, 3);
  });
}
