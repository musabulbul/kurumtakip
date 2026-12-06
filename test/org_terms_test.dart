import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:kurum_takip/controllers/institution_controller.dart';
import 'package:kurum_takip/utils/org_terms.dart';

void main() {
  tearDown(Get.reset);

  test('defaults to danışan and karma without an institution', () {
    expect(Terms.one, 'Danışan');
    expect(Terms.group, ServiceGroup.karma);
    expect(Terms.defaultGender, isNull);
  });

  test('follows the institution term with Turkish suffixes', () {
    final kurum = Get.put(InstitutionController());
    kurum.data.value = {'danisanTerimi': 'musteri', 'hizmetGrubu': 'erkek'};
    expect(Terms.one, 'Müşteri');
    expect(Terms.many, 'Müşteriler');
    expect(Terms.accusative, 'Müşteriyi');
    expect(Terms.manyDativeLower, 'müşterilere');
    expect(Terms.yourMany, 'Müşterileriniz');
    expect(Terms.upper, 'MÜŞTERİ');
    expect(Terms.defaultGender, 'ERKEK');

    kurum.data.value = {'danisanTerimi': 'hasta', 'hizmetGrubu': 'kadin'};
    expect(Terms.genitive, 'Hastanın');
    expect(Terms.lower, 'hasta');
    expect(Terms.yourManyDativeLower, 'hastalarınıza');
    expect(Terms.defaultGender, 'KADIN');

    kurum.data.value = {'danisanTerimi': 'uye'};
    expect(Terms.dativeLower, 'üyeye');
    expect(Terms.manyGenitiveLower, 'üyelerin');
    expect(Terms.upper, 'ÜYE');
  });
}
