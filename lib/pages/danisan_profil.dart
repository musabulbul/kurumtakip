import 'dart:typed_data';
import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_storage/firebase_storage.dart';
import 'package:flutter/foundation.dart' show debugPrint, kIsWeb;
import 'package:flutter_contacts/flutter_contacts.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:image_picker/image_picker.dart';
import 'package:intl/intl.dart';
import 'package:url_launcher/url_launcher.dart' as launcher;

import '../controllers/institution_controller.dart';
import '../controllers/user_controller.dart';
import '../widgets/home_icon_button.dart';
import '../utils/image_utils.dart';
import '../utils/stock_consumption_utils.dart';
import '../utils/phone_utils.dart';
import '../utils/permission_utils.dart';
import '../utils/text_utils.dart';
import '../services/notification_service.dart';
import '../services/photo_storage_service.dart';
import '../services/sms_service.dart';
import '../services/admin_reservation_service.dart';

enum _ProfileMenuAction { delete }

enum _ReservationMenuAction {
  delete,
}

enum _ReservationWhatsAppAction {
  reservationInfo,
  reminder,
}

enum _PackageMenuAction { complete, update }

enum _PaymentType { cash, card, transfer }

class _ResolvedStorageImage {
  const _ResolvedStorageImage({this.url, this.bytes});

  final String? url;
  final Uint8List? bytes;
}

class ReservationPrefill {
  const ReservationPrefill({
    required this.day,
    required this.locationName,
    required this.startMinutes,
    required this.endMinutes,
    this.locationId,
  });

  final DateTime day;
  final String locationName;
  final int startMinutes;
  final int endMinutes;
  final String? locationId;
}

class DanisanProfil extends StatefulWidget {
  const DanisanProfil({
    super.key,
    required this.id,
    this.initialReservationPrefill,
    this.openReservationFormOnStart = false,
  });

  final String id;
  final ReservationPrefill? initialReservationPrefill;
  final bool openReservationFormOnStart;

  @override
  State<DanisanProfil> createState() => _DanisanProfilState();
}

class _DanisanProfilState extends State<DanisanProfil> {
  static const bool _enableReservationLogs = true;
  static final Map<String, String> _profilePhotoCache = {};

  final UserController user = Get.find<UserController>();
  final InstitutionController kurum = Get.find<InstitutionController>();
  Map<String, dynamic>? _danisanData;
  Future<String?> _resolveStorageUrl({
    required String storagePath,
    required String fallbackUrl,
  }) async {
    final cleanedPath = storagePath.trim();
    if (cleanedPath.isEmpty) {
      return fallbackUrl.trim().isEmpty ? null : fallbackUrl;
    }
    try {
      return await FirebaseStorage.instance.ref(cleanedPath).getDownloadURL();
    } on FirebaseException catch (error) {
      debugPrint('[Photo] resolve url failed path=$cleanedPath code=${error.code}');
      return fallbackUrl.trim().isEmpty ? null : fallbackUrl;
    } catch (error) {
      debugPrint('[Photo] resolve url failed path=$cleanedPath error=$error');
      return fallbackUrl.trim().isEmpty ? null : fallbackUrl;
    }
  }

  Future<_ResolvedStorageImage?> _resolveStorageImage({
    required String storagePath,
    required String fallbackUrl,
  }) async {
    final cleanedPath = storagePath.trim();
    if (cleanedPath.isEmpty) {
      final cleanedUrl = fallbackUrl.trim();
      return cleanedUrl.isEmpty ? null : _ResolvedStorageImage(url: cleanedUrl);
    }
    try {
      final ref = FirebaseStorage.instance.ref(cleanedPath);
      if (!kIsWeb) {
        final bytes = await ref.getData(10 * 1024 * 1024);
        if (bytes != null) {
          debugPrint(
            '[Photo] resolve image bytes path=$cleanedPath size=${bytes.length}',
          );
          return _ResolvedStorageImage(bytes: bytes);
        }
      }
      final url = await ref.getDownloadURL();
      debugPrint('[Photo] resolve image url path=$cleanedPath url=$url');
      return _ResolvedStorageImage(url: url);
    } on FirebaseException catch (error) {
      debugPrint('[Photo] resolve image failed path=$cleanedPath code=${error.code}');
      final cleanedUrl = fallbackUrl.trim();
      if (cleanedUrl.isNotEmpty) {
        debugPrint('[Photo] resolve image fallback url=$cleanedUrl');
      }
      return cleanedUrl.isEmpty ? null : _ResolvedStorageImage(url: cleanedUrl);
    } catch (error) {
      debugPrint('[Photo] resolve image failed path=$cleanedPath error=$error');
      final cleanedUrl = fallbackUrl.trim();
      if (cleanedUrl.isNotEmpty) {
        debugPrint('[Photo] resolve image fallback url=$cleanedUrl');
      }
      return cleanedUrl.isEmpty ? null : _ResolvedStorageImage(url: cleanedUrl);
    }
  }
  bool _photoInitialized = false;
  bool _photoLoading = false;
  String? _photoUrl;
  bool _isDeletingStudent = false;
  bool _savingToContacts = false;
  bool _showPastReservations = false;
  bool _showPastPackages = false;
  bool _initialReservationFormHandled = false;
  final Set<String> _packageStatusUpdates = {};
  late Future<DocumentSnapshot<Map<String, dynamic>>> _profileFuture;

  DocumentReference<Map<String, dynamic>> get _danisanDoc =>
      FirebaseFirestore.instance
          .collection('kurumlar')
          .doc(kurum.data['kurumkodu'])
          .collection('danisanlar')
          .doc(widget.id);

  CollectionReference<Map<String, dynamic>> get _extraInfoCollection =>
      _danisanDoc.collection('ekbilgiler');

  CollectionReference<Map<String, dynamic>> get _reservationCollection =>
      FirebaseFirestore.instance
          .collection('kurumlar')
          .doc(kurum.data['kurumkodu'])
          .collection('rezervasyonlar');

  CollectionReference<Map<String, dynamic>> get _mekanCollection =>
      FirebaseFirestore.instance
          .collection('kurumlar')
          .doc(kurum.data['kurumkodu'])
          .collection('mekanlar');

  CollectionReference<Map<String, dynamic>> get _paymentCollection =>
      _danisanDoc.collection('odemeler');

  CollectionReference<Map<String, dynamic>> get _operationCategoryCollection =>
      FirebaseFirestore.instance
          .collection('kurumlar')
          .doc(kurum.data['kurumkodu'])
          .collection('islemKategorileri');

  CollectionReference<Map<String, dynamic>> get _packageDefinitionCollection =>
      FirebaseFirestore.instance
          .collection('kurumlar')
          .doc(kurum.data['kurumkodu'])
          .collection('paketler');

  CollectionReference<Map<String, dynamic>> get _studentPackageCollection =>
      _danisanDoc.collection('paketler');

  bool get _isManager => isManagerUser(user.data);

  bool get _canUpdateStudent => canUpdateStudent(user.data);
  bool get _canAddToContacts => canAddToContacts(user.data);

  bool get _canViewContactInfo => canViewContactInfo(user.data);

  bool get _canViewPrice => canViewPrice(user.data);

  bool get _canUpdatePrice => canUpdatePrice(user.data);

  bool get _canCreateReservation => canCreateReservation(user.data);

  bool get _canUpdateReservation => canUpdateReservation(user.data);

  bool get _canViewAllReservations => canViewAllReservations(user.data);

  bool get _canTakePayment => canTakePayment(user.data);

  bool get _canMakeSale => canMakeSale(user.data);

  bool get _canManagePackages => canManagePackages(user.data);

  void _logReservation(String message, [Object? details]) {
    if (!_enableReservationLogs) {
      return;
    }
    final suffix = details == null ? '' : ' | $details';
    debugPrint('[reservation] $message$suffix');
  }

  Future<void> _disposeReservationDrafts(
    List<_ReservationOperationDraft> entries,
    List<_ReservationOperationDraft> removedEntries,
  ) async {
    if (entries.isEmpty && removedEntries.isEmpty) {
      return;
    }
    await Future<void>.delayed(const Duration(milliseconds: 200));
    for (final entry in entries) {
      entry.dispose();
    }
    for (final entry in removedEntries) {
      entry.dispose();
    }
  }

  Future<void> _disposeControllers(List<TextEditingController> controllers) async {
    if (controllers.isEmpty) {
      return;
    }
    await Future<void>.delayed(const Duration(milliseconds: 200));
    for (final controller in controllers) {
      controller.dispose();
    }
  }

  @override
  void initState() {
    super.initState();
    _profileFuture = _danisanDoc.get();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _openInitialReservationFormIfNeeded();
    });
  }

  Future<void> _openInitialReservationFormIfNeeded() async {
    if (_initialReservationFormHandled ||
        !widget.openReservationFormOnStart ||
        widget.initialReservationPrefill == null) {
      return;
    }
    _initialReservationFormHandled = true;
    if (!_canCreateReservation) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Bu işlem için yetkiniz yok.')),
        );
      }
      return;
    }

    final kurumkodu = (kurum.data['kurumkodu'] ?? '').toString().trim();
    if (kurumkodu.isEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Kurum bilgisi bulunamadı.')),
        );
      }
      return;
    }

    final snapshot = await _danisanDoc.get();
    if (!mounted) {
      return;
    }
    final studentData = snapshot.data();
    if (studentData == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Danışan bilgisi bulunamadı.')),
      );
      return;
    }

    final locations = await _fetchMekanOptions(kurumkodu);
    if (!mounted) {
      return;
    }
    if (locations.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Rezervasyon için mekan bulunamadı.')),
      );
      return;
    }

    final prefill = widget.initialReservationPrefill!;
    _MekanOption? selectedLocation;
    final prefillLocationId = (prefill.locationId ?? '').trim();
    if (prefillLocationId.isNotEmpty) {
      for (final location in locations) {
        if (location.id == prefillLocationId) {
          selectedLocation = location;
          break;
        }
      }
    }
    selectedLocation ??= locations.firstWhere(
      (location) => location.name.trim() == prefill.locationName.trim(),
      orElse: () => locations.first,
    );
    final resolvedLocation = selectedLocation;
    if (resolvedLocation == null) {
      return;
    }

    final day = DateUtils.dateOnly(prefill.day);
    final endMinutes = prefill.endMinutes > prefill.startMinutes
        ? prefill.endMinutes
        : prefill.startMinutes + _slotDurationMinutes;
    final selection = _ReservationSelection(
      day: day,
      location: resolvedLocation,
      startMinutes: prefill.startMinutes,
      endMinutes: endMinutes,
    );
    await _showReservationForm(selection, studentData);
  }

  Widget _buildAppBarMenu() {
    if (_isDeletingStudent) {
      return const Padding(
        padding: EdgeInsets.symmetric(horizontal: 16),
        child: SizedBox(
          width: 20,
          height: 20,
          child: CircularProgressIndicator(strokeWidth: 2),
        ),
      );
    }
    return PopupMenuButton<_ProfileMenuAction>(
      onSelected: (value) {
        if (value == _ProfileMenuAction.delete) {
          _confirmDeleteStudent();
        }
      },
      itemBuilder: (context) => const [
        PopupMenuItem(
          value: _ProfileMenuAction.delete,
          child: Text('Danışanı Arşivle'),
        ),
      ],
      icon: const Icon(Icons.more_vert),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Danışan Profili'),
        actions: [
          if (_isManager) _buildAppBarMenu(),
          const HomeIconButton(),
        ],
      ),
      body: FutureBuilder<DocumentSnapshot<Map<String, dynamic>>>(
        future: _profileFuture,
        builder: (context, snapshot) {
          if (snapshot.hasError) {
            return Center(child: Text('Danışan bilgisi alınamadı: ${snapshot.error}'));
          }
          if (snapshot.connectionState == ConnectionState.waiting) {
            return const Center(child: CircularProgressIndicator());
          }
          if (!snapshot.hasData || !snapshot.data!.exists) {
            return const Center(child: Text('Danışan bulunamadı.'));
          }

          final fetchedData = snapshot.data!.data() ?? {};
          _danisanData ??= fetchedData;
          final data = _danisanData!;
          if (!_photoInitialized) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (!mounted) {
                return;
              }
              _ensurePhotoInitialized(data);
            });
          }
          return DefaultTabController(length: 4, child: Column(children: [
            Padding(padding: const EdgeInsets.fromLTRB(16, 8, 16, 0), child: _buildBalanceSection(data)),
            const TabBar(isScrollable: true, tabs: [Tab(text: 'Genel'), Tab(text: 'Randevular'), Tab(text: 'Paketler'), Tab(text: 'İşlemler')]),
            Expanded(child: TabBarView(children: [
              ListView(padding: const EdgeInsets.all(16), children: [_buildPhotoHeader(data),
                if (data['arsivlendi'] == true) FilledButton.icon(onPressed: () async {
                  await _danisanDoc.update({'arsivlendi': false});
                  if (mounted) setState(() => _danisanData = {...data, 'arsivlendi': false});
                }, icon: const Icon(Icons.unarchive_outlined), label: const Text('Arşivden çıkar'))]),
              ListView(padding: const EdgeInsets.all(16), children: [_buildReservationsSection(data)]),
              ListView(padding: const EdgeInsets.all(16), children: [_buildPackagesSection(data)]),
              ListView(padding: const EdgeInsets.all(16), children: [_buildCompletedOperationsSection()]),
            ])),
          ]));
        },
      ),
    );
  }

  void _ensurePhotoInitialized(Map<String, dynamic> data) {
    if (_photoInitialized) {
      return;
    }
    _photoInitialized = true;
    _loadPhoto(data);
  }

  Future<void> _loadPhoto(Map<String, dynamic> data) async {
    if (_photoLoading) {
      return;
    }
    final kurumkodu = (kurum.data['kurumkodu'] ?? '').toString();
    if (kurumkodu.isEmpty) {
      return;
    }
    setState(() {
      _photoLoading = true;
    });
    try {
      final url = await _tryFetchPhotoUrl(kurumkodu, data);
      if (!mounted) {
        return;
      }
      setState(() {
        _photoUrl = url;
      });
    } catch (error, stackTrace) {
      debugPrint('Photo load failed: $error\n$stackTrace');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Fotoğraf yüklenirken bir hata oluştu.')),
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          _photoLoading = false;
        });
      }
    }
  }

  Future<String?> _tryFetchPhotoUrl(String kurumkodu, Map<String, dynamic> data) async {
    if (_profilePhotoCache.containsKey(widget.id)) {
      return _profilePhotoCache[widget.id];
    }

    final candidates = <String>{
      widget.id,
    }.where((element) => element.trim().isNotEmpty).toList();

    for (final candidate in candidates) {
      try {
        final url =
            await PhotoStorageService.studentProfileRef(kurumkodu, candidate).getDownloadURL();
        debugPrint('[Photo] profile url found newPath candidate=$candidate');
        _profilePhotoCache[widget.id] = url;
        return url;
      } on FirebaseException catch (error) {
        if (error.code != 'object-not-found') {
          rethrow;
        }
      }
    }
    final legacyRef = FirebaseStorage.instance.ref('$kurumkodu/danisanlar');
    const extensions = ['jpg', 'jpeg', 'png', 'JPG', 'JPEG', 'PNG'];
    for (final candidate in candidates) {
      for (final ext in extensions) {
        try {
          final url = await legacyRef.child('${candidate.trim()}.$ext').getDownloadURL();
          debugPrint('[Photo] profile url found legacy candidate=$candidate ext=$ext');
          _profilePhotoCache[widget.id] = url;
          return url;
        } on FirebaseException catch (error) {
          if (error.code == 'object-not-found') {
            continue;
          }
          rethrow;
        }
      }
    }
    return null;
  }

  Widget _buildPhotoHeader(Map<String, dynamic> data) {
    final name = (data['adi'] ?? '').toString().trim();
    final surname = (data['soyadi'] ?? '').toString().trim();
    final fullName = [name, surname].where((e) => e.isNotEmpty).join(' ').trim();
    final createdAt = _parseDate(data['kayittarihi']) ?? _parseTimestamp(data['olusturulmaZamani']);
    final formattedDate = createdAt != null ? DateFormat('dd.MM.yyyy').format(createdAt) : '-';

    final gender = (data['cinsiyet'] ?? '').toString().trim();
    final phone = _resolvePhone(data);
    final address = (data['adres'] ?? '').toString().trim();
    final note = (data['aciklama'] ?? '').toString().trim();
    final birthDate = _parseDate(data['dogumtarihi']) ?? _parseTimestamp(data['dogumtarihi']);
    final birthDateLabel =
        birthDate != null ? DateFormat('dd.MM.yyyy').format(birthDate) : '-';
    final lastOperationTimestamp = _parseTimestamp(data['sonislemtarihi']);
    final lastOperationDate =
        lastOperationTimestamp ?? _parseDate(data['sonislemtarihi']);
    final lastOperationLabel = lastOperationDate == null
        ? '-'
        : (lastOperationTimestamp != null
            ? (_formatDateTime(lastOperationDate) ?? '-')
            : DateFormat('dd.MM.yyyy').format(lastOperationDate));
    final canViewContactInfo = _canViewContactInfo;

    return _buildSectionCard(
      child: LayoutBuilder(
        builder: (context, constraints) {
          final isWide = constraints.maxWidth > 600;
          final theme = Theme.of(context);

          final photoAvatar = Stack(
            alignment: Alignment.center,
            children: [
              GestureDetector(
                onTap: _photoUrl == null ? null : _showPhotoDialog,
                child: Hero(
                  tag: 'danisan-photo-${widget.id}',
                  child: _buildProfileAvatar(radius: isWide ? 84 : 56),
                ),
              ),
              if (_canUpdateStudent)
                Positioned(
                  top: -6,
                  left: -6,
                  child: _buildPhotoPickerButton(),
                ),
            ],
          );

          final photoColumn = Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              photoAvatar,
            ],
          );

          final infoColumn = Column(
            crossAxisAlignment: isWide ? CrossAxisAlignment.start : CrossAxisAlignment.center,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Expanded(
                    child: Text(
                      fullName.isEmpty ? 'İsimsiz Danışan' : fullName,
                      textAlign: isWide ? TextAlign.start : TextAlign.center,
                      style: TextStyle(
                        fontSize: isWide ? 20 : 18,
                        fontWeight: FontWeight.w700,
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  if (_canUpdateStudent)
                    IconButton(
                      tooltip: 'Danışanı güncelle',
                      icon: const Icon(Icons.edit_outlined),
                      onPressed: () => _showEditDetailsDialog(data),
                    ),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                'Kayıt Tarihi: $formattedDate',
                style: TextStyle(
                  fontSize: 13,
                  color: theme.textTheme.bodySmall?.color?.withOpacity(0.7),
                ),
              ),
              const SizedBox(height: 12),
              _buildInfoGrid(
                context,
                [
                  MapEntry('Cinsiyet', gender.isEmpty ? '-' : gender),
                  MapEntry('Doğum Tarihi', birthDateLabel),
                  MapEntry('Son İşlem Tarihi', lastOperationLabel),
                  if (canViewContactInfo)
                    MapEntry('Adres', address.isEmpty ? '-' : address),
                  MapEntry('Açıklama', note.isEmpty ? '-' : note),
                ],
              ),
              const SizedBox(height: 8),
              _buildPhoneInfoRow(phone),
            ],
          );

          if (isWide) {
            return Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                photoColumn,
                const SizedBox(width: 32),
                Expanded(child: infoColumn),
              ],
            );
          }
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  photoAvatar,
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                fullName.isEmpty ? 'İsimsiz Danışan' : fullName,
                                style: const TextStyle(
                                  fontSize: 18,
                                  fontWeight: FontWeight.w700,
                                ),
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                        if (_canUpdateStudent)
                          IconButton(
                            tooltip: 'Danışanı güncelle',
                            icon: const Icon(Icons.edit_outlined),
                            onPressed: () => _showEditDetailsDialog(data),
                          ),
                          ],
                        ),
                        const SizedBox(height: 4),
                        Text(
                          'Kayıt Tarihi: $formattedDate',
                          style: TextStyle(
                            fontSize: 12,
                            color: theme.textTheme.bodySmall?.color?.withOpacity(0.7),
                          ),
                        ),
                        const SizedBox(height: 6),
                        _buildPhoneInfoRow(phone),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              const SizedBox(height: 4),
              ExpansionTile(
                tilePadding: EdgeInsets.zero,
                childrenPadding: const EdgeInsets.only(bottom: 4),
                title: Text(
                  'Detaylar',
                  style: theme.textTheme.labelLarge?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                children: [
                  _buildInfoGrid(
                    context,
                    [
                      MapEntry('Cinsiyet', gender.isEmpty ? '-' : gender),
                      MapEntry('Doğum Tarihi', birthDateLabel),
                      MapEntry('Son İşlem Tarihi', lastOperationLabel),
                      if (canViewContactInfo)
                        MapEntry('Adres', address.isEmpty ? '-' : address),
                      MapEntry('Açıklama', note.isEmpty ? '-' : note),
                    ],
                  ),
                ],
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _buildBalanceSection(Map<String, dynamic> data) {
    final theme = Theme.of(context);
    final balanceValue = _parsePriceValue(data['bakiye']);
    final balanceLabel = '${_formatPrice(balanceValue)} TL';
    return _buildSectionCard(
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Bakiye',
                  style: theme.textTheme.labelLarge?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  balanceLabel,
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
          ),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              FilledButton(
                onPressed: _canTakePayment ? () => _openPaymentDialog(data) : null,
                child: const Text('Ödeme'),
              ),
              if (_canViewPrice)
                OutlinedButton.icon(
                  onPressed: _openPaymentHistoryDialog,
                  icon: const Icon(Icons.history),
                  label: const Text('Ekstre'),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildPackagesSection(Map<String, dynamic> data) {
    final theme = Theme.of(context);
    final kurumkodu = (kurum.data['kurumkodu'] ?? '').toString();
    final canAddPackage = kurumkodu.isNotEmpty && _canManagePackages;
    final canAddReservation = kurumkodu.isNotEmpty && _canCreateReservation;

    return _buildSectionCard(
      child: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
        stream: _studentPackageCollection.snapshots(),
        builder: (context, snapshot) {
          if (snapshot.hasError) {
            return const Text('Paketler yüklenemedi.');
          }
          if (!snapshot.hasData) {
            return const LinearProgressIndicator(minHeight: 2);
          }

          final items = snapshot.data!.docs
              .map((doc) => _StudentPackageItem.fromSnapshot(doc))
              .toList()
            ..sort((a, b) => b.startDate.compareTo(a.startDate));

          final activeItems = <_StudentPackageItem>[];
          final pastItems = <_StudentPackageItem>[];
          for (final item in items) {
            if (_shouldClosePackage(item)) {
              _queuePackageClose(item, reason: 'auto');
            }
            if (_isPackagePast(item)) {
              pastItems.add(item);
            } else {
              activeItems.add(item);
            }
          }

          final visibleItems = _showPastPackages ? pastItems : activeItems;

          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'Paketler',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  FilledButton(
                    onPressed: canAddPackage ? () => _openAddPackageDialog(data) : null,
                    child: const Text('+ Ekle'),
                  ),
                  const SizedBox(width: 8),
                  FilledButton.tonal(
                    onPressed: canAddPackage ? () => _openCreateCustomPackageDialog(data) : null,
                    child: const Text('Oluştur'),
                  ),
                  const SizedBox(width: 8),
                  IconButton(
                    tooltip: _showPastPackages ? 'Geçmişi gizle' : 'Geçmişi göster',
                    icon: const Icon(Icons.history),
                    color: _showPastPackages
                        ? theme.colorScheme.primary
                        : theme.colorScheme.onSurfaceVariant,
                    onPressed: () {
                      setState(() {
                        _showPastPackages = !_showPastPackages;
                      });
                    },
                  ),
                ],
              ),
              if (visibleItems.isEmpty) ...[
                if (_showPastPackages)
                  const Padding(
                    padding: EdgeInsets.only(top: 12),
                    child: Text('Geçmiş paket bulunmuyor.'),
                  ),
              ] else ...[
                const SizedBox(height: 12),
                ListView.separated(
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  itemCount: visibleItems.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 8),
                  itemBuilder: (context, index) {
                    final item = visibleItems[index];
                    return _buildPackageCard(
                      item: item,
                      isPast: _isPackagePast(item),
                      canAddReservation: canAddReservation,
                    );
                  },
                ),
              ],
            ],
          );
        },
      ),
    );
  }

  Widget _buildPackageCard({
    required _StudentPackageItem item,
    required bool isPast,
    required bool canAddReservation,
  }) {
    final theme = Theme.of(context);
    final dateLabel = item.unlimitedDuration
        ? 'Süresiz'
        : (item.endDate != null
            ? '${DateFormat('dd.MM.yyyy').format(item.startDate)} - ${DateFormat('dd.MM.yyyy').format(item.endDate!)}'
            : DateFormat('dd.MM.yyyy').format(item.startDate));
    final summaryLabel = _buildPackageSummaryLabel(item);

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: theme.colorScheme.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: theme.colorScheme.outlineVariant.withOpacity(0.5),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  item.name.isNotEmpty ? item.name : 'Paket',
                  style: theme.textTheme.bodyLarge?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              if (!isPast)
                PopupMenuButton<_PackageMenuAction>(
                  onSelected: (value) {
                    if (value == _PackageMenuAction.complete) {
                      _completePackageWithNote(item);
                    } else if (value == _PackageMenuAction.update) {
                      _openUpdatePackageDialog(item);
                    }
                  },
                  itemBuilder: (context) => const [
                    PopupMenuItem(
                      value: _PackageMenuAction.update,
                      child: Text('Güncelle'),
                    ),
                    PopupMenuItem(
                      value: _PackageMenuAction.complete,
                      child: Text('Paketi tamamla'),
                    ),
                  ],
                  icon: const Icon(Icons.more_vert),
                ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            dateLabel,
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          if (item.description.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(
              item.description,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ],
          const SizedBox(height: 6),
          Text(
            summaryLabel,
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 8),
          ...item.operations.map((operation) => _buildPackageOperationRow(operation)),
          if (!isPast) ...[
            const SizedBox(height: 8),
            Row(
              children: [
                FilledButton.tonal(
                  onPressed: canAddReservation
                      ? () => _openPackageReservation(item, _danisanData ?? {})
                      : null,
                  style: FilledButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                  ),
                  child: const Text('Rezervasyon Ekle'),
                ),
                const SizedBox(width: 8),
                FilledButton.tonal(
                  onPressed: canAddReservation
                      ? () => _openDirectSessionDialog(item, _danisanData ?? {})
                      : null,
                  style: FilledButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                  ),
                  child: const Text('İşlem Yap'),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildPackageOperationRow(_StudentPackageOperation operation) {
    final theme = Theme.of(context);
    final sessionLabel = operation.unlimited
        ? 'Toplam: Sınırsız • Yapılan: ${operation.doneSessions} • Kalan: Sınırsız'
        : 'Toplam: ${operation.totalSessions} • Yapılan: ${operation.doneSessions} • Kalan: ${operation.remainingSessions}';
    final name = operation.operationName.isNotEmpty
        ? operation.operationName
        : 'İşlem';
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Row(
        children: [
          Expanded(
            child: Text(
              name,
              style: theme.textTheme.bodyMedium?.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          const SizedBox(width: 8),
          Text(
            sessionLabel,
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }

  String _buildPackageSummaryLabel(_StudentPackageItem item) {
    final priceLabel = 'Fiyat: ${_formatPrice(item.price)} TL';
    final totalLabel = item.hasUnlimitedSessions
        ? 'Toplam: Sınırsız'
        : 'Toplam: ${item.totalSessions}';
    final remainingLabel = item.hasUnlimitedSessions
        ? 'Kalan: Sınırsız'
        : 'Kalan: ${item.remainingSessions}';
    return [
      priceLabel,
      totalLabel,
      'Yapılan: ${item.doneSessions}',
      remainingLabel,
    ].join(' • ');
  }

  bool _isPackagePast(_StudentPackageItem item) {
    if (item.status == 'gecmis') {
      return true;
    }
    return item.isExpired || item.isDepleted;
  }

  bool _shouldClosePackage(_StudentPackageItem item) {
    if (item.status == 'gecmis') {
      return false;
    }
    return item.isExpired || item.isDepleted;
  }

  void _queuePackageClose(_StudentPackageItem item, {required String reason}) {
    if (_packageStatusUpdates.contains(item.id)) {
      return;
    }
    _packageStatusUpdates.add(item.id);
    _studentPackageCollection.doc(item.id).set(
      {
        'durum': 'gecmis',
        'kapanmaNedeni': reason,
        'tamamlanmaZamani': FieldValue.serverTimestamp(),
        'updatedAt': FieldValue.serverTimestamp(),
      },
      SetOptions(merge: true),
    ).whenComplete(() {
      _packageStatusUpdates.remove(item.id);
    });
  }

  String _buildOperationSelectionLabel(_OperationOption option) {
    if (option.packageInstanceId == null || option.packageInstanceId!.isEmpty) {
      return option.label;
    }
    if (option.packageUnlimited == true) {
      return '${option.label} • Kalan: Sınırsız';
    }
    final remaining = option.packageRemaining ?? 0;
    return '${option.label} • Kalan: $remaining';
  }

  bool _isPackageOperationAvailable(_OperationOption option) {
    if (option.packageInstanceId == null || option.packageInstanceId!.isEmpty) {
      return true;
    }
    if (option.packageUnlimited == true) {
      return true;
    }
    final remaining = option.packageRemaining ?? 0;
    return remaining > 0;
  }

  Map<String, dynamic>? _buildPackageUsageUpdate(
    Map<String, dynamic> packageData,
    String? operationId,
  ) {
    if (operationId == null || operationId.isEmpty) {
      return null;
    }
    final rawOperations = packageData['islemler'];
    if (rawOperations is! List) {
      return null;
    }
    final updatedOperations = <Map<String, dynamic>>[];
    var updated = false;
    var hasUnlimited = false;
    var remainingTotal = 0;

    for (final entry in rawOperations) {
      final map = entry is Map
          ? Map<String, dynamic>.from(entry)
          : <String, dynamic>{};
      final opId = (map['operationId'] ?? '').toString();
      final unlimited = (map['sinirsiz'] ?? false) == true;
      if (unlimited) {
        hasUnlimited = true;
      }
      var doneSessions = _readInt(map['yapilanSeans']) ?? 0;
      var totalSessions = _readInt(map['seansSayisi']) ?? 0;
      var remainingSessions =
          _readInt(map['kalanSeans']) ?? (totalSessions - doneSessions);
      if (remainingSessions < 0) {
        remainingSessions = 0;
      }
      if (opId == operationId) {
        if (!unlimited && remainingSessions <= 0) return null;
        doneSessions += 1;
        if (!unlimited) {
          remainingSessions = remainingSessions > 0 ? remainingSessions - 1 : 0;
        }
        updated = true;
      }
      map['yapilanSeans'] = doneSessions;
      if (!unlimited) {
        map['kalanSeans'] = remainingSessions;
      }
      updatedOperations.add(map);
      if (!unlimited) {
        remainingTotal += remainingSessions;
      }
    }

    if (!updated) {
      return null;
    }

    final unlimitedDuration = (packageData['suresiz'] ?? false) == true;
    final endDate = _parseTimestamp(packageData['bitisTarihi']);
    final today = DateUtils.dateOnly(DateTime.now());
    final expired = !unlimitedDuration && endDate != null && endDate.isBefore(today);
    final depleted = !hasUnlimited && remainingTotal <= 0;

    final update = <String, dynamic>{
      'islemler': updatedOperations,
      'updatedAt': FieldValue.serverTimestamp(),
    };
    if (expired || depleted) {
      update['durum'] = 'gecmis';
      update['kapanmaNedeni'] = expired ? 'sure' : 'seans';
      update['tamamlanmaZamani'] = FieldValue.serverTimestamp();
    }
    return update;
  }

  Future<void> _openAddPackageDialog(Map<String, dynamic> studentData) async {
    final kurumkodu = (kurum.data['kurumkodu'] ?? '').toString();
    if (kurumkodu.isEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Kurum bilgisi bulunamadı.')),
        );
      }
      return;
    }

    final definitions = await _fetchAvailablePackageDefinitions();
    if (!mounted) {
      return;
    }
    if (definitions.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Uygun paket bulunamadı.')),
      );
      return;
    }

    final now = DateUtils.dateOnly(DateTime.now());
    _PackageDefinitionOption? selectedDefinition = definitions.first;
    DateTime startDate = now;
    DateTime endDate = DateTime(now.year + 1, now.month, now.day);
    bool unlimited = false;

    final result = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        return StatefulBuilder(
          builder: (context, setState) {
            Future<void> pickDate({required bool isStart}) async {
              final current = isStart ? startDate : endDate;
              final picked = await showDatePicker(
                context: context,
                initialDate: current,
                firstDate: DateTime(2000),
                lastDate: DateTime(2100),
              );
              if (picked == null) {
                return;
              }
              setState(() {
                if (isStart) {
                  startDate = DateUtils.dateOnly(picked);
                  if (!unlimited) {
                    endDate = DateTime(startDate.year + 1, startDate.month, startDate.day);
                  }
                } else {
                  endDate = DateUtils.dateOnly(picked);
                }
              });
            }

            final summaryOperations = selectedDefinition?.operations ?? [];

            return AlertDialog(
              title: const Text('Paket Ekle'),
              content: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    DropdownButtonFormField<_PackageDefinitionOption>(
                      value: selectedDefinition,
                      items: definitions
                          .map(
                            (option) => DropdownMenuItem<_PackageDefinitionOption>(
                              value: option,
                              child: Text(option.name.isNotEmpty ? option.name : 'Paket'),
                            ),
                          )
                          .toList(),
                      onChanged: (value) {
                        setState(() {
                          selectedDefinition = value;
                        });
                      },
                      decoration: const InputDecoration(
                        labelText: 'Paket',
                        border: OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextFormField(
                      readOnly: true,
                      decoration: const InputDecoration(
                        labelText: 'Başlama tarihi',
                        border: OutlineInputBorder(),
                        suffixIcon: Icon(Icons.calendar_today_outlined),
                      ),
                      controller:
                          TextEditingController(text: DateFormat('dd.MM.yyyy').format(startDate)),
                      onTap: () => pickDate(isStart: true),
                    ),
                    const SizedBox(height: 12),
                    SwitchListTile(
                      value: unlimited,
                      onChanged: (value) {
                        setState(() {
                          unlimited = value;
                        });
                      },
                      title: const Text('Süresiz'),
                      contentPadding: EdgeInsets.zero,
                    ),
                    const SizedBox(height: 8),
                    TextFormField(
                      readOnly: true,
                      enabled: !unlimited,
                      decoration: const InputDecoration(
                        labelText: 'Bitiş tarihi',
                        border: OutlineInputBorder(),
                        suffixIcon: Icon(Icons.calendar_today_outlined),
                      ),
                      controller: TextEditingController(
                        text: unlimited ? 'Süresiz' : DateFormat('dd.MM.yyyy').format(endDate),
                      ),
                      onTap: unlimited ? null : () => pickDate(isStart: false),
                    ),
                    const SizedBox(height: 12),
                    if (summaryOperations.isNotEmpty)
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            'Paket işlemleri',
                            style: TextStyle(fontWeight: FontWeight.w600),
                          ),
                          const SizedBox(height: 6),
                          ...summaryOperations.map((operation) {
                            final sessionLabel = operation.unlimited
                                ? 'Sınırsız'
                                : '${operation.sessionCount} seans';
                            return Padding(
                              padding: const EdgeInsets.only(bottom: 4),
                              child: Text(
                                '${operation.label} • $sessionLabel',
                                style: Theme.of(context).textTheme.bodySmall,
                              ),
                            );
                          }),
                        ],
                      ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(dialogContext).pop(false),
                  child: const Text('Vazgeç'),
                ),
                FilledButton(
                  onPressed: () {
                    if (selectedDefinition == null) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('Lütfen paket seçin.')),
                      );
                      return;
                    }
                    if (!unlimited && endDate.isBefore(startDate)) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(
                          content: Text('Bitiş tarihi başlangıçtan önce olamaz.'),
                        ),
                      );
                      return;
                    }
                    Navigator.of(dialogContext).pop(true);
                  },
                  child: const Text('Kaydet'),
                ),
              ],
            );
          },
        );
      },
    );

    if (result != true || selectedDefinition == null) {
      return;
    }

    await _saveStudentPackage(
      studentData: studentData,
      definition: selectedDefinition!,
      startDate: startDate,
      endDate: unlimited ? null : endDate,
      unlimited: unlimited,
    );
  }

  Future<void> _openCreateCustomPackageDialog(Map<String, dynamic> studentData) async {
    final kurumkodu = (kurum.data['kurumkodu'] ?? '').toString();
    if (kurumkodu.isEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Kurum bilgisi bulunamadı.')),
        );
      }
      return;
    }

    final operationOptions = await _fetchOperationOptions(kurumkodu);
    if (!mounted) return;

    final now = DateUtils.dateOnly(DateTime.now());
    final nameController = TextEditingController();
    final descriptionController = TextEditingController();
    final priceController = TextEditingController();
    DateTime startDate = now;
    DateTime endDate = DateTime(now.year + 1, now.month, now.day);
    bool unlimited = false;
    final selectedOperations = <_CustomPackageOp>[];

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            Future<void> pickDate({required bool isStart}) async {
              final current = isStart ? startDate : endDate;
              final picked = await showDatePicker(
                context: context,
                initialDate: current,
                firstDate: DateTime(2000),
                lastDate: DateTime(2100),
                helpText: isStart ? 'Başlama tarihi seçin' : 'Bitiş tarihi seçin',
              );
              if (picked == null) return;
              setDialogState(() {
                if (isStart) {
                  startDate = DateUtils.dateOnly(picked);
                  if (!unlimited) {
                    endDate = DateTime(startDate.year + 1, startDate.month, startDate.day);
                  }
                } else {
                  endDate = DateUtils.dateOnly(picked);
                }
              });
            }

            Future<void> addOrEditOperation({_CustomPackageOp? existing}) async {
              if (operationOptions.isEmpty) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('İşlem listesi bulunamadı.')),
                );
                return;
              }
              final result = await _showCustomPackageOperationPicker(
                options: operationOptions,
                existing: existing,
                usedIds: selectedOperations
                    .where((op) => op != existing)
                    .map((op) => op.operationId)
                    .toSet(),
              );
              if (result == null) return;
              setDialogState(() {
                if (existing == null) {
                  selectedOperations.add(result);
                } else {
                  final index = selectedOperations.indexWhere(
                    (op) => op.operationId == existing.operationId,
                  );
                  if (index != -1) selectedOperations[index] = result;
                }
              });
            }

            return AlertDialog(
              title: const Text('Özel Paket Oluştur'),
              content: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TextField(
                      controller: nameController,
                      textCapitalization: TextCapitalization.words,
                      decoration: const InputDecoration(
                        labelText: 'Paket adı (opsiyonel)',
                        border: OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: descriptionController,
                      maxLines: 2,
                      decoration: const InputDecoration(
                        labelText: 'Açıklama (opsiyonel)',
                        border: OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextFormField(
                      readOnly: true,
                      decoration: const InputDecoration(
                        labelText: 'Başlama tarihi',
                        border: OutlineInputBorder(),
                        suffixIcon: Icon(Icons.calendar_today_outlined),
                      ),
                      controller: TextEditingController(
                        text: DateFormat('dd.MM.yyyy').format(startDate),
                      ),
                      onTap: () => pickDate(isStart: true),
                    ),
                    const SizedBox(height: 12),
                    SwitchListTile(
                      value: unlimited,
                      onChanged: (value) {
                        setDialogState(() {
                          unlimited = value;
                        });
                      },
                      title: const Text('Süresiz'),
                      contentPadding: EdgeInsets.zero,
                    ),
                    const SizedBox(height: 8),
                    TextFormField(
                      readOnly: true,
                      enabled: !unlimited,
                      decoration: const InputDecoration(
                        labelText: 'Bitiş tarihi',
                        border: OutlineInputBorder(),
                        suffixIcon: Icon(Icons.calendar_today_outlined),
                      ),
                      controller: TextEditingController(
                        text: unlimited ? 'Süresiz' : DateFormat('dd.MM.yyyy').format(endDate),
                      ),
                      onTap: unlimited ? null : () => pickDate(isStart: false),
                    ),
                    const SizedBox(height: 12),
                    if (selectedOperations.isNotEmpty) ...[
                      Builder(
                        builder: (context) {
                          final total = selectedOperations.fold(
                            0.0,
                            (acc, op) =>
                                acc + (op.unlimited ? 0 : op.sessionCount * op.unitPrice),
                          );
                          final formatted = total % 1 == 0
                              ? total.toStringAsFixed(0)
                              : total.toStringAsFixed(2);
                          return Align(
                            alignment: Alignment.centerLeft,
                            child: Text(
                              'Tüm işlem toplamı: $formatted TL',
                              style: Theme.of(context).textTheme.labelSmall?.copyWith(
                                    color:
                                        Theme.of(context).colorScheme.onSurfaceVariant,
                                  ),
                            ),
                          );
                        },
                      ),
                      const SizedBox(height: 8),
                    ],
                    TextField(
                      controller: priceController,
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      decoration: const InputDecoration(
                        labelText: 'Fiyat (TL)',
                        border: OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 16),
                    Row(
                      children: [
                        const Expanded(
                          child: Text(
                            'İşlemler',
                            style: TextStyle(fontWeight: FontWeight.w600),
                          ),
                        ),
                        TextButton.icon(
                          onPressed: () => addOrEditOperation(),
                          icon: const Icon(Icons.add),
                          label: const Text('Ekle'),
                        ),
                      ],
                    ),
                    if (selectedOperations.isEmpty)
                      const Padding(
                        padding: EdgeInsets.only(top: 4, bottom: 12),
                        child: Text('Henüz işlem eklenmedi.'),
                      )
                    else
                      Column(
                        children: selectedOperations.map((op) {
                          final sessionLabel =
                              op.unlimited ? 'Sınırsız' : '${op.sessionCount} seans';
                          return ListTile(
                            contentPadding: EdgeInsets.zero,
                            title: Text(op.label),
                            subtitle: Text(sessionLabel),
                            trailing: Wrap(
                              spacing: 4,
                              children: [
                                IconButton(
                                  icon: const Icon(Icons.edit_outlined),
                                  tooltip: 'İşlemi düzenle',
                                  onPressed: () => addOrEditOperation(existing: op),
                                ),
                                IconButton(
                                  icon: const Icon(Icons.delete_outline),
                                  tooltip: 'İşlemi sil',
                                  onPressed: () {
                                    setDialogState(() {
                                      selectedOperations.remove(op);
                                    });
                                  },
                                ),
                              ],
                            ),
                          );
                        }).toList(),
                      ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(dialogContext).pop(false),
                  child: const Text('Vazgeç'),
                ),
                FilledButton(
                  onPressed: () {
                    final rawPrice = priceController.text.trim().replaceAll(',', '.');
                    final price = double.tryParse(rawPrice) ?? 0;
                    if (price <= 0) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('Fiyat 0\'dan büyük olmalı.')),
                      );
                      return;
                    }
                    if (!unlimited && endDate.isBefore(startDate)) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(
                          content: Text('Bitiş tarihi başlama tarihinden önce olamaz.'),
                        ),
                      );
                      return;
                    }
                    if (selectedOperations.isEmpty) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('En az bir işlem ekleyin.')),
                      );
                      return;
                    }
                    Navigator.of(dialogContext).pop(true);
                  },
                  child: const Text('Kaydet'),
                ),
              ],
            );
          },
        );
      },
    );

    if (confirmed != true || !mounted) return;

    await _saveCustomStudentPackage(
      studentData: studentData,
      name: nameController.text.trim(),
      description: descriptionController.text.trim(),
      price: double.tryParse(priceController.text.trim().replaceAll(',', '.')) ?? 0,
      startDate: startDate,
      endDate: unlimited ? null : endDate,
      unlimited: unlimited,
      operations: List.from(selectedOperations),
    );
  }

  Future<_CustomPackageOp?> _showCustomPackageOperationPicker({
    required List<_OperationOption> options,
    required Set<String> usedIds,
    _CustomPackageOp? existing,
  }) async {
    _OperationOption? selectedOption;
    if (existing != null) {
      try {
        selectedOption = options.firstWhere((op) => op.id == existing.operationId);
      } catch (_) {
        selectedOption = options.isNotEmpty ? options.first : null;
      }
    }
    final sessionController = TextEditingController(
      text: existing == null || existing.unlimited ? '' : existing.sessionCount.toString(),
    );
    bool unlimited = existing?.unlimited ?? false;

    return showDialog<_CustomPackageOp>(
      context: context,
      builder: (context) {
        return StatefulBuilder(
          builder: (context, setState) {
            return AlertDialog(
              title: Text(existing == null ? 'İşlem Ekle' : 'İşlem Güncelle'),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  DropdownButtonFormField<_OperationOption>(
                    value: selectedOption,
                    items: options
                        .map(
                          (op) => DropdownMenuItem<_OperationOption>(
                            value: op,
                            child: Text(op.label),
                          ),
                        )
                        .toList(),
                    onChanged: (value) => setState(() => selectedOption = value),
                    decoration: const InputDecoration(
                      labelText: 'İşlem',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 12),
                  SwitchListTile(
                    value: unlimited,
                    onChanged: (value) {
                      setState(() {
                        unlimited = value;
                        if (unlimited) sessionController.text = '';
                      });
                    },
                    title: const Text('Sınırsız'),
                    contentPadding: EdgeInsets.zero,
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: sessionController,
                    keyboardType: TextInputType.number,
                    enabled: !unlimited,
                    decoration: const InputDecoration(
                      labelText: 'Seans sayısı',
                      border: OutlineInputBorder(),
                    ),
                  ),
                ],
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(context).pop(),
                  child: const Text('Vazgeç'),
                ),
                ElevatedButton(
                  onPressed: () {
                    final option = selectedOption;
                    if (option == null) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('Lütfen bir işlem seçin.')),
                      );
                      return;
                    }
                    if (usedIds.contains(option.id)) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('Bu işlem zaten eklendi.')),
                      );
                      return;
                    }
                    int sessionCount = 0;
                    if (!unlimited) {
                      sessionCount = int.tryParse(sessionController.text.trim()) ?? 0;
                      if (sessionCount <= 0) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content: Text('Seans sayısı 1 veya daha büyük olmalı.'),
                          ),
                        );
                        return;
                      }
                    }
                    Navigator.of(context).pop(
                      _CustomPackageOp(
                        operationId: option.id,
                        operationName: option.name,
                        categoryId: option.categoryId,
                        categoryName: option.categoryName,
                        sessionCount: sessionCount,
                        unlimited: unlimited,
                        unitPrice: option.price,
                      ),
                    );
                  },
                  child: Text(existing == null ? 'Ekle' : 'Kaydet'),
                ),
              ],
            );
          },
        );
      },
    );
  }

  Future<void> _saveCustomStudentPackage({
    required Map<String, dynamic> studentData,
    required String name,
    required String description,
    required double price,
    required DateTime startDate,
    required DateTime? endDate,
    required bool unlimited,
    required List<_CustomPackageOp> operations,
  }) async {
    final now = DateTime.now();
    final stamp = DateFormat('yyyyMMddHHmmss').format(now);
    final seed = now.microsecondsSinceEpoch.toString().padLeft(16, '0');
    final code = 'PKG-$stamp-${seed.substring(seed.length - 6)}';

    final payload = <String, dynamic>{
      'paketId': '',
      'paketKodu': code,
      'paketAdi': name,
      if (description.isNotEmpty) 'paketAciklama': description,
      'baslamaTarihi': Timestamp.fromDate(startDate),
      if (!unlimited && endDate != null) 'bitisTarihi': Timestamp.fromDate(endDate),
      'suresiz': unlimited,
      'fiyat': price,
      'islemler': operations.map((op) => op.toStudentMap()).toList(),
      'kurumId': (kurum.data['kurumkodu'] ?? '').toString(),
      'durum': 'aktif',
      'createdAt': FieldValue.serverTimestamp(),
      'updatedAt': FieldValue.serverTimestamp(),
    };

    try {
      final batch = FirebaseFirestore.instance.batch();
      final docRef = _studentPackageCollection.doc();
      batch.set(docRef, payload);
      batch.update(_danisanDoc, {
        'bakiye': FieldValue.increment(price),
        'sonislemtarihi': FieldValue.serverTimestamp(),
      });
      await batch.commit();
      if (mounted && _danisanData != null) {
        setState(() {
          final currentBalance = _parsePriceValue(_danisanData?['bakiye']);
          _danisanData = {
            ...?_danisanData,
            'bakiye': currentBalance + price,
            'sonislemtarihi': Timestamp.now(),
          };
        });
      }
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Özel paket oluşturuldu.')),
        );
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Paket oluşturulamadı: $error')),
        );
      }
    }
  }

  // ── Paketi Güncelle ────────────────────────────────────────────────────────

  Future<void> _openUpdatePackageDialog(_StudentPackageItem item) async {
    final kurumkodu = (kurum.data['kurumkodu'] ?? '').toString();
    final operationOptions = await _fetchOperationOptions(kurumkodu);
    if (!mounted) return;

    // Mevcut işlemleri _CustomPackageOp'a dönüştür (unitPrice bilinmediği için 0)
    final selectedOperations = item.operations
        .map((op) => _CustomPackageOp(
              operationId: op.operationId,
              operationName: op.operationName,
              categoryId: op.categoryId,
              categoryName: op.categoryName,
              sessionCount: op.totalSessions,
              unlimited: op.unlimited,
              unitPrice: 0,
            ))
        .toList();

    final nameController = TextEditingController(text: item.name);
    final descriptionController = TextEditingController(text: item.description);
    final priceController = TextEditingController(
      text: item.price % 1 == 0
          ? item.price.toStringAsFixed(0)
          : item.price.toStringAsFixed(2),
    );
    DateTime startDate = item.startDate;
    DateTime endDate = item.endDate ??
        DateTime(item.startDate.year + 1, item.startDate.month, item.startDate.day);
    bool unlimited = item.unlimitedDuration;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            Future<void> pickDate({required bool isStart}) async {
              final picked = await showDatePicker(
                context: context,
                initialDate: isStart ? startDate : endDate,
                firstDate: DateTime(2000),
                lastDate: DateTime(2100),
                helpText: isStart ? 'Başlama tarihi seçin' : 'Bitiş tarihi seçin',
              );
              if (picked == null) return;
              setDialogState(() {
                if (isStart) {
                  startDate = DateUtils.dateOnly(picked);
                } else {
                  endDate = DateUtils.dateOnly(picked);
                }
              });
            }

            Future<void> addOrEditOperation({_CustomPackageOp? existing}) async {
              if (operationOptions.isEmpty) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('İşlem listesi bulunamadı.')),
                );
                return;
              }
              final result = await _showCustomPackageOperationPicker(
                options: operationOptions,
                existing: existing,
                usedIds: selectedOperations
                    .where((op) => op != existing)
                    .map((op) => op.operationId)
                    .toSet(),
              );
              if (result == null) return;
              setDialogState(() {
                if (existing == null) {
                  selectedOperations.add(result);
                } else {
                  final idx = selectedOperations
                      .indexWhere((op) => op.operationId == existing.operationId);
                  if (idx != -1) selectedOperations[idx] = result;
                }
              });
            }

            return AlertDialog(
              title: const Text('Paketi Güncelle'),
              content: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TextField(
                      controller: nameController,
                      textCapitalization: TextCapitalization.words,
                      decoration: const InputDecoration(
                        labelText: 'Paket adı (opsiyonel)',
                        border: OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: descriptionController,
                      maxLines: 2,
                      decoration: const InputDecoration(
                        labelText: 'Açıklama (opsiyonel)',
                        border: OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextFormField(
                      readOnly: true,
                      decoration: const InputDecoration(
                        labelText: 'Başlama tarihi',
                        border: OutlineInputBorder(),
                        suffixIcon: Icon(Icons.calendar_today_outlined),
                      ),
                      controller: TextEditingController(
                        text: DateFormat('dd.MM.yyyy').format(startDate),
                      ),
                      onTap: () => pickDate(isStart: true),
                    ),
                    const SizedBox(height: 12),
                    SwitchListTile(
                      value: unlimited,
                      onChanged: (v) => setDialogState(() => unlimited = v),
                      title: const Text('Süresiz'),
                      contentPadding: EdgeInsets.zero,
                    ),
                    const SizedBox(height: 8),
                    TextFormField(
                      readOnly: true,
                      enabled: !unlimited,
                      decoration: const InputDecoration(
                        labelText: 'Bitiş tarihi',
                        border: OutlineInputBorder(),
                        suffixIcon: Icon(Icons.calendar_today_outlined),
                      ),
                      controller: TextEditingController(
                        text: unlimited
                            ? 'Süresiz'
                            : DateFormat('dd.MM.yyyy').format(endDate),
                      ),
                      onTap: unlimited ? null : () => pickDate(isStart: false),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: priceController,
                      keyboardType:
                          const TextInputType.numberWithOptions(decimal: true),
                      decoration: const InputDecoration(
                        labelText: 'Fiyat (TL)',
                        border: OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 16),
                    Row(
                      children: [
                        const Expanded(
                          child: Text('İşlemler',
                              style: TextStyle(fontWeight: FontWeight.w600)),
                        ),
                        TextButton.icon(
                          onPressed: () => addOrEditOperation(),
                          icon: const Icon(Icons.add),
                          label: const Text('Ekle'),
                        ),
                      ],
                    ),
                    if (selectedOperations.isEmpty)
                      const Padding(
                        padding: EdgeInsets.only(top: 4, bottom: 12),
                        child: Text('Henüz işlem eklenmedi.'),
                      )
                    else
                      Column(
                        children: selectedOperations.map((op) {
                          final existing = item.operations
                              .where((e) => e.operationId == op.operationId)
                              .firstOrNull;
                          final doneLabel = existing != null && existing.doneSessions > 0
                              ? ' (Yapılan: ${existing.doneSessions})'
                              : '';
                          final sessionLabel = op.unlimited
                              ? 'Sınırsız$doneLabel'
                              : '${op.sessionCount} seans$doneLabel';
                          return ListTile(
                            contentPadding: EdgeInsets.zero,
                            title: Text(op.label),
                            subtitle: Text(sessionLabel),
                            trailing: Wrap(
                              spacing: 4,
                              children: [
                                IconButton(
                                  icon: const Icon(Icons.edit_outlined),
                                  tooltip: 'İşlemi düzenle',
                                  onPressed: () => addOrEditOperation(existing: op),
                                ),
                                IconButton(
                                  icon: const Icon(Icons.delete_outline),
                                  tooltip: 'İşlemi sil',
                                  onPressed: () => setDialogState(
                                      () => selectedOperations.remove(op)),
                                ),
                              ],
                            ),
                          );
                        }).toList(),
                      ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(dialogContext).pop(false),
                  child: const Text('Vazgeç'),
                ),
                FilledButton(
                  onPressed: () {
                    final rawPrice =
                        priceController.text.trim().replaceAll(',', '.');
                    final price = double.tryParse(rawPrice) ?? 0;
                    if (price <= 0) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('Fiyat 0\'dan büyük olmalı.')),
                      );
                      return;
                    }
                    if (!unlimited && endDate.isBefore(startDate)) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(
                          content:
                              Text('Bitiş tarihi başlama tarihinden önce olamaz.'),
                        ),
                      );
                      return;
                    }
                    if (selectedOperations.isEmpty) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('En az bir işlem ekleyin.')),
                      );
                      return;
                    }
                    Navigator.of(dialogContext).pop(true);
                  },
                  child: const Text('Kaydet'),
                ),
              ],
            );
          },
        );
      },
    );

    if (confirmed != true || !mounted) return;

    await _updateStudentPackage(
      item: item,
      name: nameController.text.trim(),
      description: descriptionController.text.trim(),
      price: double.tryParse(priceController.text.trim().replaceAll(',', '.')) ?? 0,
      startDate: startDate,
      endDate: unlimited ? null : endDate,
      unlimited: unlimited,
      operations: List.from(selectedOperations),
    );
  }

  Future<void> _updateStudentPackage({
    required _StudentPackageItem item,
    required String name,
    required String description,
    required double price,
    required DateTime startDate,
    required DateTime? endDate,
    required bool unlimited,
    required List<_CustomPackageOp> operations,
  }) async {
    // Mevcut seans ilerlemesini koru
    final updatedOps = operations.map((op) {
      final existing =
          item.operations.where((e) => e.operationId == op.operationId).firstOrNull;
      final done = existing?.doneSessions ?? 0;
      final remaining = op.unlimited ? 0 : (op.sessionCount - done).clamp(0, op.sessionCount);
      final map = <String, dynamic>{
        'operationId': op.operationId,
        'operationName': op.operationName,
        'categoryId': op.categoryId,
        'categoryName': op.categoryName,
        'seansSayisi': op.sessionCount,
        'sinirsiz': op.unlimited,
        'yapilanSeans': done,
      };
      if (!op.unlimited) map['kalanSeans'] = remaining;
      return map;
    }).toList();

    try {
      await _studentPackageCollection.doc(item.id).update({
        'paketAdi': name,
        'paketAciklama': description,
        'baslamaTarihi': Timestamp.fromDate(startDate),
        'bitisTarihi': unlimited ? FieldValue.delete() : Timestamp.fromDate(endDate!),
        'suresiz': unlimited,
        'fiyat': price,
        'islemler': updatedOps,
        'updatedAt': FieldValue.serverTimestamp(),
      });
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Paket güncellendi.')),
        );
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Paket güncellenemedi: $error')),
        );
      }
    }
  }

  // ── Direkt İşlem Yap ───────────────────────────────────────────────────────

  Future<void> _openDirectSessionDialog(
    _StudentPackageItem package,
    Map<String, dynamic> studentData,
  ) async {
    final kurumkodu = (kurum.data['kurumkodu'] ?? '').toString();
    if (kurumkodu.isEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Kurum bilgisi bulunamadı.')),
        );
      }
      return;
    }

    final availableOps = package.operations
        .where((op) => op.unlimited || op.remainingSessions > 0)
        .toList();
    if (availableOps.isEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Paket seans hakkı bulunmuyor.')),
        );
      }
      return;
    }

    // Tam işlem tanımlarını (mekanIds için) ve mekanları yükle
    final operationDefs = await _fetchOperationOptions(kurumkodu);
    final allLocations = await _fetchMekanOptions(kurumkodu);
    final users = _isManager ? await _fetchUserOptions(kurumkodu) : <_UserOption>[];
    if (!mounted) return;

    _StudentPackageOperation selectedOp = availableOps.first;
    _MekanOption? selectedLocation;
    _UserOption? selectedUser;
    final noteController = TextEditingController();

    List<_MekanOption> locationsFor(_StudentPackageOperation op) {
      final def = operationDefs.where((d) => d.id == op.operationId).firstOrNull;
      if (def == null || def.mekanIds.isEmpty) return allLocations;
      final filtered = allLocations.where((m) => def.mekanIds.contains(m.id)).toList();
      return filtered.isEmpty ? allLocations : filtered;
    }

    _UserOption? defaultUserFor(_StudentPackageOperation op) {
      final def = operationDefs.where((d) => d.id == op.operationId).firstOrNull;
      if (def == null) return null;
      return users.where((u) {
        if (def.defaultUserId?.isNotEmpty == true) return u.id == def.defaultUserId;
        if (def.defaultUserName?.isNotEmpty == true) {
          return u.shortLabel == def.defaultUserName ||
              u.displayName == def.defaultUserName;
        }
        return false;
      }).firstOrNull;
    }

    // İlk seçim için konum ve kullanıcı ayarla
    final initialLocations = locationsFor(selectedOp);
    selectedLocation =
        initialLocations.length == 1 ? initialLocations.first : null;
    if (_isManager) {
      final currentUserId = _currentUserId();
      final currentUserName = _currentUserDisplayName();
      selectedUser = defaultUserFor(selectedOp) ??
          _findUserOption(users, id: currentUserId, name: currentUserName);
    }

    var isSaving = false;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            final filteredLocations = locationsFor(selectedOp);

            return AlertDialog(
              title: const Text('İşlem Yap'),
              content: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    DropdownButtonFormField<_StudentPackageOperation>(
                      value: selectedOp,
                      items: availableOps
                          .map((op) => DropdownMenuItem(
                                value: op,
                                child: Text(
                                  op.operationName.isNotEmpty
                                      ? op.operationName
                                      : 'İşlem',
                                ),
                              ))
                          .toList(),
                      onChanged: isSaving
                          ? null
                          : (op) {
                              if (op == null) return;
                              setDialogState(() {
                                selectedOp = op;
                                final locs = locationsFor(op);
                                selectedLocation =
                                    locs.length == 1 ? locs.first : null;
                                if (_isManager) {
                                  selectedUser = defaultUserFor(op) ??
                                      _findUserOption(users,
                                          id: _currentUserId(),
                                          name: _currentUserDisplayName());
                                }
                              });
                            },
                      decoration: const InputDecoration(
                        labelText: 'İşlem',
                        border: OutlineInputBorder(),
                      ),
                      isExpanded: true,
                    ),
                    const SizedBox(height: 12),
                    if (filteredLocations.length == 1)
                      InputDecorator(
                        decoration: const InputDecoration(
                          labelText: 'Mekan',
                          border: OutlineInputBorder(),
                        ),
                        child: Text(filteredLocations.first.name),
                      )
                    else
                      DropdownButtonFormField<_MekanOption>(
                        value: filteredLocations.contains(selectedLocation)
                            ? selectedLocation
                            : null,
                        items: filteredLocations
                            .map((m) => DropdownMenuItem(
                                  value: m,
                                  child: Text(m.name),
                                ))
                            .toList(),
                        onChanged: isSaving
                            ? null
                            : (m) => setDialogState(() => selectedLocation = m),
                        decoration: const InputDecoration(
                          labelText: 'Mekan',
                          border: OutlineInputBorder(),
                        ),
                        isExpanded: true,
                      ),
                    const SizedBox(height: 12),
                    if (_isManager)
                      DropdownButtonFormField<_UserOption>(
                        value: selectedUser,
                        items: users
                            .map((u) => DropdownMenuItem(
                                  value: u,
                                  child: Text(u.displayName),
                                ))
                            .toList(),
                        onChanged: isSaving
                            ? null
                            : (u) => setDialogState(() => selectedUser = u),
                        decoration: const InputDecoration(
                          labelText: 'İşlemi yapan',
                          border: OutlineInputBorder(),
                        ),
                        isExpanded: true,
                      )
                    else
                      InputDecorator(
                        decoration: const InputDecoration(
                          labelText: 'İşlemi yapan',
                          border: OutlineInputBorder(),
                        ),
                        child: Text(_currentUserDisplayName()),
                      ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: noteController,
                      maxLines: 2,
                      decoration: const InputDecoration(
                        labelText: 'Not (opsiyonel)',
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed:
                      isSaving ? null : () => Navigator.of(dialogContext).pop(false),
                  child: const Text('Vazgeç'),
                ),
                FilledButton(
                  onPressed: isSaving
                      ? null
                      : () async {
                          final loc = filteredLocations.length == 1
                              ? filteredLocations.first
                              : selectedLocation;
                          if (loc == null) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(content: Text('Lütfen mekan seçin.')),
                            );
                            return;
                          }
                          setDialogState(() => isSaving = true);
                          final ok = await _saveDirectSession(
                            package: package,
                            operation: selectedOp,
                            location: loc,
                            assignedUserId: _isManager
                                ? (selectedUser?.id ?? _currentUserId())
                                : _currentUserId(),
                            assignedUserName: _isManager
                                ? (selectedUser?.displayName ??
                                    _currentUserDisplayName())
                                : _currentUserDisplayName(),
                            note: noteController.text.trim(),
                            studentData: studentData,
                          );
                          if (!mounted) return;
                          if (ok) {
                            if (dialogContext.mounted) {
                              Navigator.of(dialogContext).pop(true);
                            }
                          } else {
                            setDialogState(() => isSaving = false);
                          }
                        },
                  child: const Text('Kaydet'),
                ),
              ],
            );
          },
        );
      },
    );

    noteController.dispose();

    if (confirmed == true && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('İşlem kaydedildi.')),
      );
    }
  }

  Future<bool> _saveDirectSession({
    required _StudentPackageItem package,
    required _StudentPackageOperation operation,
    required _MekanOption location,
    required String assignedUserId,
    required String assignedUserName,
    required String note,
    required Map<String, dynamic> studentData,
  }) async {
    final performedById = _currentUserId();
    final performedByName = _currentUserDisplayName();

    final payload = <String, dynamic>{
      'locationId': location.id,
      'locationName': location.name,
      'operationId': operation.operationId,
      'operationName': operation.operationName,
      'operationCategoryId': operation.categoryId,
      'operationCategoryName': operation.categoryName,
      'operationPrice': 0,
      'assignedUserId': assignedUserId,
      'assignedUserName': assignedUserName,
      'performedById': performedById,
      'performedByName': performedByName,
      'note': note,
      'kurumId': (kurum.data['kurumkodu'] ?? '').toString(),
      'entryType': 'direct',
      'paketId': package.id,
      'paketKodu': package.code,
      'paketAdi': package.name,
      'completedAt': FieldValue.serverTimestamp(),
    };

    try {
      final institutionId = (kurum.data['kurumkodu'] ?? '').toString();
      await AdminReservationService().save(
        orgId: institutionId, customerId: widget.id, reservationId: '',
        update: false, payload: payload, directPackage: true,
      );
      // Atanan kullanıcıya bildirim (kendisi kaydediyorsa gerek yok).
      if (assignedUserId.isNotEmpty && assignedUserId != performedById) {
        final studentName = _getStudentDisplayName();
        final kurumkodu = (kurum.data['kurumkodu'] ?? '').toString();
        final notif = NotificationService();
        final allowed = await notif.canReceiveAssignmentNotification(
          userId: assignedUserId,
        );
        if (allowed) {
          notif.sendToUser(
            userId: assignedUserId,
            baslik: 'Yeni İşlem Ataması',
            mesaj: '${operation.operationName}${studentName.isNotEmpty ? ' — $studentName' : ''}',
            tip: 'atama',
            veri: {'danisanId': widget.id, 'kurumkodu': kurumkodu},
          ).ignore();
        }
      }
      return true;
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('İşlem kaydedilemedi: $error')),
        );
      }
      return false;
    }
  }

  Future<List<_PackageDefinitionOption>> _fetchAvailablePackageDefinitions() async {
    final snapshot = await _packageDefinitionCollection.get();
    final now = DateUtils.dateOnly(DateTime.now());
    final definitions = <_PackageDefinitionOption>[];

    for (final doc in snapshot.docs) {
      final data = doc.data();
      final endDate = _parseTimestamp(data['bitisTarihi']);
      if (endDate != null && endDate.isBefore(now)) {
        continue;
      }
      definitions.add(_PackageDefinitionOption.fromSnapshot(doc));
    }

    definitions.sort((a, b) => a.name.compareTo(b.name));
    return definitions;
  }

  Future<void> _saveStudentPackage({
    required Map<String, dynamic> studentData,
    required _PackageDefinitionOption definition,
    required DateTime startDate,
    required DateTime? endDate,
    required bool unlimited,
  }) async {
    final payload = <String, dynamic>{
      'paketId': definition.id,
      'paketKodu': definition.code,
      'paketAdi': definition.name,
      'paketAciklama': definition.description,
      'baslamaTarihi': Timestamp.fromDate(startDate),
      if (!unlimited && endDate != null) 'bitisTarihi': Timestamp.fromDate(endDate),
      'suresiz': unlimited,
      'fiyat': definition.price,
      'islemler': definition.operations.map((operation) => operation.toStudentMap()).toList(),
      'kurumId': (kurum.data['kurumkodu'] ?? '').toString(),
      'durum': 'aktif',
      'createdAt': FieldValue.serverTimestamp(),
      'updatedAt': FieldValue.serverTimestamp(),
    };

    try {
      final batch = FirebaseFirestore.instance.batch();
      final docRef = _studentPackageCollection.doc();
      batch.set(docRef, payload);
      batch.update(_danisanDoc, {
        'bakiye': FieldValue.increment(definition.price),
        'sonislemtarihi': FieldValue.serverTimestamp(),
      });
      await batch.commit();
      if (mounted && _danisanData != null) {
        setState(() {
          final currentBalance = _parsePriceValue(_danisanData?['bakiye']);
          _danisanData = {
            ...?_danisanData,
            'bakiye': currentBalance + definition.price,
            'sonislemtarihi': Timestamp.now(),
          };
        });
      }
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Paket eklendi.')),
        );
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Paket eklenemedi: $error')),
        );
      }
    }
  }

  Future<void> _openPackageReservation(
    _StudentPackageItem package,
    Map<String, dynamic> studentData,
  ) async {
    if (!_canCreateReservation) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Bu işlem için yetkiniz yok.')),
        );
      }
      return;
    }
    final selection = await _openReservationTable();
    if (!mounted || selection == null) {
      return;
    }
    final options = _buildPackageOperationOptions(package);
    if (options.isEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Paket işlem listesi bulunamadı.')),
        );
      }
      return;
    }
    if (!options.any(_isPackageOperationAvailable)) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Paket seans hakkı bulunmuyor.')),
        );
      }
      return;
    }
    await _showReservationForm(
      selection,
      studentData,
      allowedOperations: options,
      package: package,
    );
  }

  List<_OperationOption> _buildPackageOperationOptions(
    _StudentPackageItem package,
  ) {
    return package.operations.map((operation) {
      return _OperationOption(
        id: operation.operationId,
        name: operation.operationName,
        categoryId: operation.categoryId,
        categoryName: operation.categoryName,
        price: 0,
        packageInstanceId: package.id,
        packageCode: package.code,
        packageName: package.name,
        packageRemaining: operation.remainingSessions,
        packageTotal: operation.totalSessions,
        packageDone: operation.doneSessions,
        packageUnlimited: operation.unlimited,
      );
    }).toList();
  }

  Future<void> _completePackageWithNote(_StudentPackageItem item) async {
    final noteController = TextEditingController();
    final result = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          title: const Text('Paketi Tamamla'),
          content: TextField(
            controller: noteController,
            minLines: 2,
            maxLines: 4,
            decoration: const InputDecoration(
              labelText: 'Açıklama',
              border: OutlineInputBorder(),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('Vazgeç'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: const Text('Tamamla'),
            ),
          ],
        );
      },
    );

    if (result != true) {
      return;
    }

    await _studentPackageCollection.doc(item.id).set(
      {
        'durum': 'gecmis',
        'tamamlanmaNotu': noteController.text.trim(),
        'tamamlanmaZamani': FieldValue.serverTimestamp(),
        'updatedAt': FieldValue.serverTimestamp(),
      },
      SetOptions(merge: true),
    );
  }

  Future<void> _openPaymentDialog(Map<String, dynamic> data) async {
    final balanceValue = _parsePriceValue(data['bakiye']);
    final amountController = TextEditingController(
      text: balanceValue > 0 ? _formatPrice(balanceValue) : '',
    );
    final noteController = TextEditingController();
    var selectedType = _PaymentType.cash;
    var isSaving = false;

    final result = await showDialog<bool>(
      context: context,
      barrierDismissible: !isSaving,
      builder: (dialogContext) {
        return StatefulBuilder(
          builder: (context, setState) {
            return AlertDialog(
              title: const Text('Ödeme Al'),
              content: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TextFormField(
                      controller: amountController,
                      keyboardType:
                          const TextInputType.numberWithOptions(decimal: true),
                      decoration: const InputDecoration(
                        labelText: 'Tutar (TL)',
                        border: OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 12),
                    DropdownButtonFormField<_PaymentType>(
                      value: selectedType,
                      items: _PaymentType.values
                          .map(
                            (type) => DropdownMenuItem(
                              value: type,
                              child: Text(_paymentTypeLabel(type)),
                            ),
                          )
                          .toList(),
                      onChanged: isSaving
                          ? null
                          : (value) {
                              if (value == null) {
                                return;
                              }
                              setState(() {
                                selectedType = value;
                              });
                            },
                      decoration: const InputDecoration(
                        labelText: 'Ödeme Türü',
                        border: OutlineInputBorder(),
                      ),
                      isExpanded: true,
                    ),
                    const SizedBox(height: 12),
                    TextFormField(
                      controller: noteController,
                      decoration: const InputDecoration(
                        labelText: 'Açıklama (opsiyonel)',
                        border: OutlineInputBorder(),
                      ),
                      minLines: 2,
                      maxLines: 3,
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: isSaving ? null : () => Navigator.of(dialogContext).pop(),
                  child: const Text('Vazgeç'),
                ),
                FilledButton(
                  onPressed: isSaving
                      ? null
                      : () async {
                          final amount =
                              _parsePrice(amountController.text.trim());
                          if (amount <= 0) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(
                                content: Text('Geçerli bir tutar girin.'),
                              ),
                            );
                            return;
                          }
                          setState(() {
                            isSaving = true;
                          });
                          final saved = await _savePayment(
                            data: data,
                            amount: amount,
                            type: selectedType,
                            note: noteController.text.trim(),
                          );
                          if (!mounted || !dialogContext.mounted) {
                            return;
                          }
                          setState(() {
                            isSaving = false;
                          });
                          if (saved) {
                            Navigator.of(dialogContext).pop(true);
                          }
                        },
                  child: isSaving
                      ? const SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Text('Tamamlandı'),
                ),
              ],
            );
          },
        );
      },
    );

    await _disposeControllers([amountController, noteController]);

    if (result == true && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Ödeme kaydedildi.')),
      );
    }
  }

  void _openPaymentHistoryDialog() {
    if (!_canViewPrice) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Bu işlem için yetkiniz yok.')),
        );
      }
      return;
    }
    showDialog<void>(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          title: const Text('Hesap Ekstresi'),
          content: SizedBox(
            width: 680,
            child: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
              stream: _paymentCollection.orderBy('createdAt', descending: true).snapshots(),
              builder: (context, paymentSnapshot) {
                if (paymentSnapshot.hasError) {
                  return const Text('Ödemeler yüklenemedi.');
                }
                if (!paymentSnapshot.hasData) {
                  return const Center(child: CircularProgressIndicator());
                }
                return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
                  stream: _danisanDoc.collection('islemler').snapshots(),
                  builder: (context, operationSnapshot) {
                    if (operationSnapshot.hasError) {
                      return const Text('İşlemler yüklenemedi.');
                    }
                    if (!operationSnapshot.hasData) {
                      return const Center(child: CircularProgressIndicator());
                    }
                    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
                      stream: _studentPackageCollection.snapshots(),
                      builder: (context, packageSnapshot) {
                        if (packageSnapshot.hasError) {
                          return const Text('Paketler yüklenemedi.');
                        }
                        if (!packageSnapshot.hasData) {
                          return const Center(child: CircularProgressIndicator());
                        }
                        final entries = _buildAccountStatementEntries(
                          payments: paymentSnapshot.data!.docs,
                          operations: operationSnapshot.data!.docs,
                          packages: packageSnapshot.data!.docs,
                        );
                        if (entries.isEmpty) {
                          return const Text('Henüz hareket bulunmuyor.');
                        }
                        final scrollController = ScrollController();
                        return ConstrainedBox(
                          constraints: const BoxConstraints(maxHeight: 420),
                          child: Scrollbar(
                            controller: scrollController,
                            thumbVisibility: true,
                            child: SingleChildScrollView(
                              controller: scrollController,
                              primary: false,
                              child: _buildAccountStatementTable(entries),
                            ),
                          ),
                        );
                      },
                    );
                  },
                );
              },
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: const Text('Kapat'),
            ),
          ],
        );
      },
    );
  }

  List<_AccountStatementEntry> _buildAccountStatementEntries({
    required List<QueryDocumentSnapshot<Map<String, dynamic>>> payments,
    required List<QueryDocumentSnapshot<Map<String, dynamic>>> operations,
    required List<QueryDocumentSnapshot<Map<String, dynamic>>> packages,
  }) {
    final entries = <_AccountStatementEntry>[];

    for (final doc in operations) {
      final data = doc.data();
      final entryType = (data['entryType'] ?? '').toString().trim().toLowerCase();
      final operationName = (data['operationName'] ?? '').toString().trim();
      final performedBy =
          _shortenDisplayLabel((data['performedByName'] ?? '').toString().trim());
      final price = _readDouble(data['operationPrice']) ?? 0;
      final completedAt = _readTimestamp(data['completedAt']);
      final createdAt = _readTimestamp(data['createdAt']);
      final operationTypeLabel = entryType == 'sale' ? 'Satış' : 'Hizmet';
      final detailParts = <String>[
        if (operationName.isNotEmpty) operationName else 'İşlem',
        if (performedBy.isNotEmpty) performedBy,
      ];
      entries.add(
        _AccountStatementEntry(
          date: completedAt ?? createdAt,
          label: '$operationTypeLabel - ${detailParts.join(' - ')}',
          debit: price,
          credit: 0,
        ),
      );
    }

    for (final doc in payments) {
      final data = doc.data();
      final amount = _readDouble(data['amount']) ?? 0;
      final type = _parsePaymentType(data['type']?.toString());
      final createdAt = _readTimestamp(data['createdAt']);
      entries.add(
        _AccountStatementEntry(
          date: createdAt,
          label: 'Ödeme - ${_paymentTypeLabel(type)}',
          debit: 0,
          credit: amount,
        ),
      );
    }

    for (final doc in packages) {
      final data = doc.data();
      final amount = _readDouble(data['fiyat']) ?? 0;
      if (amount <= 0) {
        continue;
      }
      final name = (data['paketAdi'] ?? data['adi'] ?? '').toString().trim();
      final createdAt =
          _readTimestamp(data['createdAt']) ?? _readTimestamp(data['baslamaTarihi']);
      entries.add(
        _AccountStatementEntry(
          date: createdAt,
          label: 'Paket - ${name.isNotEmpty ? name : 'Paket'}',
          debit: amount,
          credit: 0,
        ),
      );
    }

    entries.sort((a, b) {
      final first = a.date ?? DateTime(0);
      final second = b.date ?? DateTime(0);
      return first.compareTo(second);
    });

    double runningBalance = 0;
    for (final entry in entries) {
      runningBalance += entry.debit - entry.credit;
      entry.balance = runningBalance;
    }

    entries.sort((a, b) {
      final first = a.date ?? DateTime(0);
      final second = b.date ?? DateTime(0);
      return second.compareTo(first);
    });

    return entries;
  }

  Widget _buildAccountStatementTable(List<_AccountStatementEntry> entries) {
    final theme = Theme.of(context);
    final headerStyle =
        theme.textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w700);

    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: DataTable(
        headingTextStyle: headerStyle,
        columnSpacing: 16,
        columns: const [
          DataColumn(label: Text('Tarih Saat')),
          DataColumn(label: Text('İşlem')),
          DataColumn(label: Text('Borç'), numeric: true),
          DataColumn(label: Text('Ödeme'), numeric: true),
          DataColumn(label: Text('Bakiye'), numeric: true),
        ],
        rows: entries.map((entry) {
          final dateLabel = _formatDateTime(entry.date) ?? '-';
          final debitLabel =
              entry.debit > 0 ? '${_formatPrice(entry.debit)} TL' : '';
          final creditLabel =
              entry.credit > 0 ? '${_formatPrice(entry.credit)} TL' : '';
          final balanceLabel = '${_formatPrice(entry.balance)} TL';
          return DataRow(
            cells: [
              DataCell(Text(dateLabel)),
              DataCell(Text(entry.label)),
              DataCell(Align(
                alignment: Alignment.centerRight,
                child: Text(debitLabel),
              )),
              DataCell(Align(
                alignment: Alignment.centerRight,
                child: Text(creditLabel),
              )),
              DataCell(Align(
                alignment: Alignment.centerRight,
                child: Text(balanceLabel),
              )),
            ],
          );
        }).toList(),
      ),
    );
  }

  void _openManualOperationDialog() {
    _openOperationEntryDialog(title: 'İşlem Ekle', entryType: 'operation');
  }

  void _openManualSaleDialog() {
    if (!_canMakeSale) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Bu işlem için yetkiniz yok.')),
        );
      }
      return;
    }
    _openStockSaleDialog();
  }

  Future<void> _openStockSaleDialog() async {
    final kurumkodu = (kurum.data['kurumkodu'] ?? '').toString();
    if (kurumkodu.isEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Kurum bilgisi bulunamadı.')),
        );
      }
      return;
    }

    final products = await _fetchStockProducts(kurumkodu);
    if (!mounted) {
      return;
    }
    if (products.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Satış için ürün bulunamadı.')),
      );
      return;
    }

    final searchController = TextEditingController();
    final quantityController = TextEditingController();
    final priceController = TextEditingController();
    final noteController = TextEditingController();
    _StockProductOption selectedProduct = products.first;
    if (selectedProduct.price != null) {
      priceController.text = selectedProduct.price!.toStringAsFixed(2);
    }
    bool isSaving = false;

    Future<void> updateSelection(
      _StockProductOption? product,
      void Function(void Function()) setState,
    ) async {
      if (product == null) {
        return;
      }
      setState(() {
        selectedProduct = product;
        if (product.price != null) {
          priceController.text = product.price!.toStringAsFixed(2);
        } else {
          priceController.text = '';
        }
      });
    }

    final result = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        return StatefulBuilder(
          builder: (context, setState) {
            final query = normalizeTr(searchController.text);
            final filtered = query.isEmpty
                ? products
                : products
                    .where(
                      (product) => normalizeTr(product.name).contains(query),
                    )
                    .toList();
            if (filtered.isNotEmpty &&
                !filtered.any((product) => product.id == selectedProduct.id)) {
              selectedProduct = filtered.first;
              if (selectedProduct.price != null) {
                priceController.text = selectedProduct.price!.toStringAsFixed(2);
              }
            }
            final totalPrice = _parsePrice(quantityController.text.trim()) *
                (_parsePrice(priceController.text.trim()));

            return AlertDialog(
              title: const Text('Satış Ekle'),
              content: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TextField(
                      controller: searchController,
                      textInputAction: TextInputAction.search,
                      decoration: InputDecoration(
                        labelText: 'Ürün ara',
                        prefixIcon: const Icon(Icons.search),
                        suffixIcon: searchController.text.isEmpty
                            ? null
                            : IconButton(
                                icon: const Icon(Icons.close),
                                onPressed: () {
                                  searchController.clear();
                                  setState(() {});
                                },
                              ),
                        border: const OutlineInputBorder(),
                      ),
                      onChanged: (_) => setState(() {}),
                    ),
                    const SizedBox(height: 12),
                    DropdownButtonFormField<_StockProductOption>(
                      value: filtered.isNotEmpty ? selectedProduct : null,
                      items: filtered
                          .map(
                            (product) => DropdownMenuItem(
                              value: product,
                              child: Text(product.label),
                            ),
                          )
                          .toList(),
                      onChanged: isSaving
                          ? null
                          : (value) => updateSelection(value, setState),
                      decoration: const InputDecoration(
                        labelText: 'Ürün',
                        border: OutlineInputBorder(),
                      ),
                      isExpanded: true,
                    ),
                    if (filtered.isEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: Text(
                          'Eşleşen ürün bulunamadı.',
                          style: Theme.of(context).textTheme.bodySmall?.copyWith(
                                color: Theme.of(context)
                                    .colorScheme
                                    .onSurfaceVariant,
                              ),
                        ),
                      ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: quantityController,
                      keyboardType:
                          const TextInputType.numberWithOptions(decimal: true),
                      decoration: InputDecoration(
                        labelText: 'Miktar',
                        suffixText: selectedProduct.unit,
                        border: const OutlineInputBorder(),
                      ),
                      onChanged: (_) => setState(() {}),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: priceController,
                      enabled: _canUpdatePrice && !isSaving,
                      keyboardType:
                          const TextInputType.numberWithOptions(decimal: true),
                      decoration: const InputDecoration(
                        labelText: 'Birim satış fiyatı',
                        suffixText: 'TL',
                        border: OutlineInputBorder(),
                      ),
                      onChanged: (_) => setState(() {}),
                    ),
                    const SizedBox(height: 8),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: Text(
                        'Toplam: ${totalPrice.toStringAsFixed(2)} TL',
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                              color: Theme.of(context)
                                  .colorScheme
                                  .onSurfaceVariant,
                            ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: noteController,
                      minLines: 2,
                      maxLines: 3,
                      decoration: const InputDecoration(
                        labelText: 'Açıklama (opsiyonel)',
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: isSaving
                      ? null
                      : () => Navigator.of(dialogContext).pop(),
                  child: const Text('Vazgeç'),
                ),
                FilledButton(
                  onPressed: isSaving
                      ? null
                      : () async {
                          final quantity =
                              _parsePrice(quantityController.text.trim());
                          if (quantity <= 0) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(
                                content: Text('Geçerli bir miktar girin.'),
                              ),
                            );
                            return;
                          }
                          final unitPrice =
                              _parsePrice(priceController.text.trim());
                          if (unitPrice < 0) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(
                                content: Text('Geçerli bir fiyat girin.'),
                              ),
                            );
                            return;
                          }
                          if ((selectedProduct.stock ?? 0) < quantity) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(content: Text('Stok yetersiz.')),
                            );
                            return;
                          }
                          setState(() {
                            isSaving = true;
                          });
                          final saved = await _saveStockSale(
                            product: selectedProduct,
                            quantity: quantity,
                            unitPrice: unitPrice,
                            note: noteController.text.trim(),
                          );
                          if (!mounted || !dialogContext.mounted) {
                            return;
                          }
                          setState(() {
                            isSaving = false;
                          });
                          if (saved) {
                            Navigator.of(dialogContext).pop(true);
                          }
                        },
                  child: isSaving
                      ? const SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Text('Kaydet'),
                ),
              ],
            );
          },
        );
      },
    );

    await _disposeControllers([
      searchController,
      quantityController,
      priceController,
      noteController,
    ]);

    if (result == true && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Satış kaydedildi.')),
      );
    }
  }

  Future<List<_StockProductOption>> _fetchStockProducts(String kurumkodu) async {
    final querySnapshot = await FirebaseFirestore.instance
        .collection('kurumlar')
        .doc(kurumkodu)
        .collection('stokUrunler')
        .orderBy('ad')
        .get();

    return querySnapshot.docs.map((doc) {
      final data = doc.data();
      return _StockProductOption(
        id: doc.id,
        name: (data['ad'] ?? '').toString().trim(),
        unit: (data['birim'] ?? '').toString().trim(),
        price: _readDouble(data['fiyat']),
        stock: _readDouble(data['stok']),
      );
    }).toList();
  }

  Future<bool> _saveStockSale({
    required _StockProductOption product,
    required double quantity,
    required double unitPrice,
    required String note,
  }) async {
    final kurumkodu = (kurum.data['kurumkodu'] ?? '').toString();
    if (kurumkodu.isEmpty) {
      return false;
    }

    final productRef = FirebaseFirestore.instance
        .collection('kurumlar')
        .doc(kurumkodu)
        .collection('stokUrunler')
        .doc(product.id);
    final movementRef = FirebaseFirestore.instance
        .collection('kurumlar')
        .doc(kurumkodu)
        .collection('stokHareketleri')
        .doc();
    final operationRef = _danisanDoc.collection('islemler').doc();

    final totalPrice = quantity * unitPrice;
    final performedByName = _resolveUserDisplayName(user.data);
    final performedById = _currentUserId();
    final customerName = _resolveStudentName(_danisanData ?? {});

    try {
      await FirebaseFirestore.instance.runTransaction((transaction) async {
        final snapshot = await transaction.get(productRef);
        final currentStock = _readDouble(snapshot.data()?['stok']) ?? 0;
        if (currentStock < quantity) {
          throw 'Stok yetersiz.';
        }
        transaction.update(productRef, {
          'stok': FieldValue.increment(-quantity),
          'updatedAt': FieldValue.serverTimestamp(),
        });
        transaction.set(movementRef, {
          'urunId': product.id,
          'urunAdi': product.name,
          'birim': product.unit,
          'miktar': quantity,
          'unitPrice': unitPrice,
          'totalPrice': totalPrice,
          'tip': 'satis',
          'note': note,
          'danisanId': widget.id,
          'danisanAdi': customerName,
          'createdAt': FieldValue.serverTimestamp(),
          'createdById': performedById,
          'createdByName': performedByName,
        });
        transaction.set(operationRef, {
          'operationName': product.name,
          'operationPrice': totalPrice,
          'operationCategoryName': 'STOK',
          'operationId': product.id,
          'assignedUserId': performedById,
          'assignedUserName': performedByName,
          'performedById': performedById,
          'performedByName': performedByName,
          'note': note,
          'kurumId': (kurum.data['kurumkodu'] ?? '').toString(),
      'entryType': 'sale',
          'quantity': quantity,
          'unit': product.unit,
          'unitPrice': unitPrice,
          'completedAt': FieldValue.serverTimestamp(),
        });
        transaction.update(_danisanDoc, {
          'bakiye': FieldValue.increment(totalPrice),
          'sonislemtarihi': FieldValue.serverTimestamp(),
        });
      });
      if (mounted && _danisanData != null) {
        setState(() {
          final currentBalance = _parsePriceValue(_danisanData?['bakiye']);
          _danisanData = {
            ...?_danisanData,
            'bakiye': currentBalance + totalPrice,
            'sonislemtarihi': Timestamp.now(),
          };
        });
      }
      return true;
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Satış kaydedilemedi: $error')),
        );
      }
      return false;
    }
  }

  Future<void> _openOperationEntryDialog({
    required String title,
    required String entryType,
  }) async {
    final kurumkodu = (kurum.data['kurumkodu'] ?? '').toString();
    if (kurumkodu.isEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Kurum bilgisi bulunamadı.')),
        );
      }
      return;
    }

    final locations = await _fetchMekanOptions(kurumkodu);
    final operations = await _fetchOperationOptions(kurumkodu);
    final users = _isManager ? await _fetchUserOptions(kurumkodu) : <_UserOption>[];

    if (!mounted) {
      return;
    }
    if (locations.isEmpty || operations.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('İşlem bilgileri yüklenemedi.')),
      );
      return;
    }

    _MekanOption? selectedLocation = locations.first;
    _OperationOption? selectedOperation;
    final priceController = TextEditingController();
    final noteController = TextEditingController();
    final currentUserId = _currentUserId();
    final currentUserName = _currentUserDisplayName();
    _UserOption? selectedUser = _isManager
        ? _findUserOption(users, id: currentUserId, name: currentUserName)
        : null;
    var isSaving = false;

    Future<void> applyDefaultUser(
      _OperationOption? operation,
      void Function(void Function()) setState,
    ) async {
      if (operation == null) {
        return;
      }
      if (operation.price > 0 &&
          (priceController.text.trim().isEmpty || !_canUpdatePrice)) {
        priceController.text = _formatPrice(operation.price);
      }
      if (!_isManager) {
        return;
      }
      _UserOption? matchedUser;
      for (final user in users) {
        if (operation.defaultUserId != null &&
            operation.defaultUserId!.isNotEmpty &&
            user.id == operation.defaultUserId) {
          matchedUser = user;
          break;
        }
        if (operation.defaultUserName != null &&
            operation.defaultUserName!.isNotEmpty &&
            (user.shortLabel == operation.defaultUserName ||
                user.displayName == operation.defaultUserName)) {
          matchedUser = user;
          break;
        }
      }
      if (matchedUser != null) {
        setState(() {
          selectedUser = matchedUser;
        });
      }
    }

    final result = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        return StatefulBuilder(
          builder: (context, setState) {
            return AlertDialog(
              title: Text(title),
              content: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    DropdownButtonFormField<_MekanOption>(
                      value: selectedLocation,
                      items: locations
                          .map(
                            (location) => DropdownMenuItem(
                              value: location,
                              child: Text(location.name),
                            ),
                          )
                          .toList(),
                      onChanged: isSaving
                          ? null
                          : (value) {
                              setState(() {
                                selectedLocation = value;
                                // Reset operation if it's no longer valid for the new mekan
                                if (selectedOperation != null) {
                                  final ids = selectedOperation!.mekanIds;
                                  final stillValid = ids.isEmpty ||
                                      (value != null && ids.contains(value.id));
                                  if (!stillValid) {
                                    selectedOperation = null;
                                    priceController.clear();
                                  }
                                }
                              });
                            },
                      decoration: const InputDecoration(
                        labelText: 'Mekan',
                        border: OutlineInputBorder(),
                      ),
                      isExpanded: true,
                    ),
                    const SizedBox(height: 12),
                    Builder(
                      builder: (context) {
                        final filteredOps = operations.where((op) {
                          if (op.mekanIds.isEmpty) return true;
                          return selectedLocation != null &&
                              op.mekanIds.contains(selectedLocation!.id);
                        }).toList();
                        final validSelectedOp =
                            filteredOps.contains(selectedOperation)
                                ? selectedOperation
                                : null;
                        return DropdownButtonFormField<_OperationOption>(
                          initialValue: validSelectedOp,
                          items: filteredOps
                              .map(
                                (operation) => DropdownMenuItem(
                                  value: operation,
                                  child: Text(operation.label),
                                ),
                              )
                              .toList(),
                          onChanged: isSaving
                              ? null
                              : (value) async {
                                  setState(() {
                                    selectedOperation = value;
                                  });
                                  await applyDefaultUser(value, setState);
                                },
                          decoration: const InputDecoration(
                            labelText: 'İşlem',
                            border: OutlineInputBorder(),
                          ),
                          isExpanded: true,
                        );
                      },
                    ),
                    const SizedBox(height: 12),
                    TextFormField(
                      controller: priceController,
                      enabled: _canUpdatePrice && !isSaving,
                      keyboardType:
                          const TextInputType.numberWithOptions(decimal: true),
                      decoration: const InputDecoration(
                        labelText: 'Ücret (TL)',
                        border: OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 12),
                    if (_isManager)
                      DropdownButtonFormField<_UserOption?>(
                        value: selectedUser,
                        items: [
                          const DropdownMenuItem<_UserOption?>(
                            value: null,
                            child: Text('Kullanıcı seç'),
                          ),
                          ...users.map(
                            (user) => DropdownMenuItem<_UserOption?>(
                              value: user,
                              child: Text(user.displayName),
                            ),
                          ),
                        ],
                        onChanged: isSaving
                            ? null
                            : (value) {
                                setState(() {
                                  selectedUser = value;
                                });
                              },
                        decoration: const InputDecoration(
                          labelText: 'Kullanıcı',
                          border: OutlineInputBorder(),
                        ),
                        isExpanded: true,
                      )
                    else
                      TextFormField(
                        initialValue: currentUserName.isEmpty ? '-' : currentUserName,
                        enabled: false,
                        decoration: const InputDecoration(
                          labelText: 'Kullanıcı',
                          border: OutlineInputBorder(),
                        ),
                      ),
                    const SizedBox(height: 12),
                    TextFormField(
                      controller: noteController,
                      decoration: const InputDecoration(
                        labelText: 'Açıklama (opsiyonel)',
                        border: OutlineInputBorder(),
                      ),
                      minLines: 2,
                      maxLines: 3,
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: isSaving ? null : () => Navigator.of(dialogContext).pop(),
                  child: const Text('Vazgeç'),
                ),
                FilledButton(
                  onPressed: isSaving
                      ? null
                      : () async {
                          if (selectedLocation == null || selectedOperation == null) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(
                                content: Text('Lütfen tüm alanları doldurun.'),
                              ),
                            );
                            return;
                          }
                          final rawPrice = priceController.text.trim();
                          final double? price =
                              _tryParsePrice(rawPrice, emptyAsZero: true);
                          if (price == null || price < 0) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(
                                content: Text('Ücret boş, 0 veya pozitif bir değer olmalı.'),
                              ),
                            );
                            return;
                          }
                          final resolvedPrice = price;
                          setState(() {
                            isSaving = true;
                          });
                          final performerId = _isManager
                              ? (selectedUser?.id ?? currentUserId)
                              : currentUserId;
                          final rawPerformerName = _isManager
                              ? (selectedUser?.shortLabel ?? currentUserName)
                              : currentUserName;
                          final performerName = _shortenDisplayLabel(rawPerformerName);
                          final saved = await _saveManualOperation(
                            location: selectedLocation!,
                            operation: selectedOperation!,
                            price: resolvedPrice,
                            assignedUserId: performerId,
                            assignedUserName: performerName.isNotEmpty
                                ? performerName
                                : rawPerformerName,
                            performedById: performerId,
                            performedByName: performerName.isNotEmpty
                                ? performerName
                                : rawPerformerName,
                            note: noteController.text.trim(),
                            entryType: entryType,
                          );
                          if (!mounted || !dialogContext.mounted) {
                            return;
                          }
                          setState(() {
                            isSaving = false;
                          });
                          if (saved) {
                            Navigator.of(dialogContext).pop(true);
                          }
                        },
                  child: isSaving
                      ? const SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Text('Kaydet'),
                ),
              ],
            );
          },
        );
      },
    );

    await _disposeControllers([priceController, noteController]);

    if (result == true && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('İşlem kaydedildi.')),
      );
    }
  }

  Widget _buildReservationsSection(Map<String, dynamic> data) {
    final theme = Theme.of(context);
    final kurumkodu = (kurum.data['kurumkodu'] ?? '').toString();
    final canAddReservation = kurumkodu.isNotEmpty && _canCreateReservation;

    return _buildSectionCard(
      child: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
        stream: _danisanDoc.collection('islemler').snapshots(),
        builder: (context, snapshot) {
          final completedByReservation = snapshot.hasData
              ? _extractCompletedOperationKeys(snapshot.data!.docs)
              : <String, Set<String>>{};
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'Rezervasyonlar',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  FilledButton(
                    onPressed: canAddReservation ? () => _handleAddReservation(data) : null,
                    child: const Text('+ Ekle'),
                  ),
                  const SizedBox(width: 8),
                  IconButton(
                    tooltip:
                        _showPastReservations ? 'Geçmişi gizle' : 'Geçmişi göster',
                    icon: const Icon(Icons.history),
                    color: _showPastReservations
                        ? theme.colorScheme.primary
                        : theme.colorScheme.onSurfaceVariant,
                    onPressed: () {
                      setState(() {
                        _showPastReservations = !_showPastReservations;
                      });
                    },
                  ),
                ],
              ),
              const SizedBox(height: 12),
              _buildReservationList(completedByReservation),
            ],
          );
        },
      ),
    );
  }

  Widget _buildReservationList(
    Map<String, Set<String>> completedByReservation,
  ) {
    final kurumkodu = (kurum.data['kurumkodu'] ?? '').toString();
    if (kurumkodu.isEmpty) {
      return const Text('Rezervasyonlar yüklenemedi.');
    }

    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: _reservationCollection.where('customerId', isEqualTo: widget.id).snapshots(),
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return const Text('Rezervasyonlar alınamadı.');
        }
        if (!snapshot.hasData) {
          return const LinearProgressIndicator(minHeight: 2);
        }

        final entries = snapshot.data!.docs
            .map((doc) => _ReservationEntry.fromSnapshot(doc))
            .toList()
          ..sort((a, b) {
            final first = a.date ?? DateTime(0);
            final second = b.date ?? DateTime(0);
            return second.compareTo(first);
          });

        final visibleEntries = entries
            .where((entry) {
              final isCompleted =
                  _isReservationCompleted(entry, completedByReservation);
              return _showPastReservations ? isCompleted : !isCompleted;
            })
            .toList();

        if (visibleEntries.isEmpty) {
          return Text(
            _showPastReservations
                ? 'Geçmiş rezervasyon bulunmuyor.'
                : 'Henüz rezervasyon bulunmuyor.',
          );
        }

        return ListView.separated(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          itemCount: visibleEntries.length,
          separatorBuilder: (_, __) => const SizedBox(height: 8),
          itemBuilder: (context, index) {
            final entry = visibleEntries[index];
            return _buildReservationCard(entry, completedByReservation);
          },
        );
      },
    );
  }

  Widget _buildCompletedOperationsSection() {
    final theme = Theme.of(context);
    final kurumkodu = (kurum.data['kurumkodu'] ?? '').toString();
    if (kurumkodu.isEmpty) {
      return _buildSectionCard(
        child: Text(
          'İşlemler yüklenemedi.',
          style: theme.textTheme.bodyMedium,
        ),
      );
    }

    return _buildSectionCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  'İşlemler',
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              FilledButton.tonal(
                onPressed: _openManualOperationDialog,
                style: FilledButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                ),
                child: const Text('İşlem+'),
              ),
              const SizedBox(width: 8),
              FilledButton.tonal(
                onPressed: _canMakeSale ? _openManualSaleDialog : null,
                style: FilledButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                ),
                child: const Text('Satış+'),
              ),
            ],
          ),
          const SizedBox(height: 12),
          StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
            stream: _danisanDoc
                .collection('islemler')
                .orderBy('completedAt', descending: true)
                .snapshots(),
            builder: (context, snapshot) {
              if (snapshot.hasError) {
                return const Text('İşlemler yüklenemedi.');
              }
              if (!snapshot.hasData) {
                return const LinearProgressIndicator(minHeight: 2);
              }
              final docs = snapshot.data!.docs;
              if (docs.isEmpty) {
                return const Text('Henüz işlem bulunmuyor.');
              }
              return ListView.separated(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                itemCount: docs.length,
                separatorBuilder: (_, __) => const SizedBox(height: 8),
                itemBuilder: (context, index) {
                  final data = docs[index].data();
                  final operationName =
                      (data['operationName'] ?? '').toString().trim();
                  final performedBy =
                      (data['performedByName'] ?? '').toString().trim();
                  final performedByLabel = performedBy.isNotEmpty
                      ? _shortenDisplayLabel(performedBy)
                      : '';
                  final note = (data['note'] ?? '').toString().trim();
                  final price = _readDouble(data['operationPrice']);
                  final packageName = (data['paketAdi'] ?? '').toString().trim();
                  final priceLabel = _canViewPrice
                      ? (packageName.isNotEmpty
                          ? packageName
                          : (price != null ? '${_formatPrice(price)} TL' : '-'))
                      : '-';
                  final completedAt = _formatDateTime(_readTimestamp(data['completedAt']));
                  final locationName =
                      (data['locationName'] ?? '').toString().trim();
                  final reservationDate =
                      _formatDateTime(_readTimestamp(data['reservationDate']));
                  final contextParts = <String>[
                    if (locationName.isNotEmpty) locationName,
                    if (reservationDate != null) reservationDate,
                    if (packageName.isNotEmpty) 'Paket: $packageName',
                  ];
                  return Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: theme.colorScheme.surface,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: theme.colorScheme.outlineVariant.withOpacity(0.5),
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                operationName.isNotEmpty
                                    ? operationName
                                    : 'İşlem',
                                style: theme.textTheme.bodyMedium?.copyWith(
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                            Text(
                              priceLabel,
                              style: theme.textTheme.bodyMedium?.copyWith(
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            const SizedBox(width: 8),
                            IconButton(
                              tooltip: 'Fotoğraflar',
                              onPressed: () => _openCompletedOperationPhotoDialog(
                                operationId: docs[index].id,
                                operationName: operationName,
                              ),
                              icon: const Icon(Icons.photo_library_outlined),
                              iconSize: 20,
                              padding: EdgeInsets.zero,
                              visualDensity: VisualDensity.compact,
                              constraints: const BoxConstraints(
                                minWidth: 36,
                                minHeight: 36,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        if (contextParts.isNotEmpty)
                          Text(
                            contextParts.join(' • '),
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                        const SizedBox(height: 4),
                        Text(
                          'İşlemi yapan: '
                          '${performedByLabel.isNotEmpty ? performedByLabel : '-'}',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                        if (note.isNotEmpty) ...[
                          const SizedBox(height: 4),
                          Text(
                            'Açıklama: $note',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                        if (completedAt != null) ...[
                          const SizedBox(height: 2),
                          Text(
                            'Tamamlandı: $completedAt',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ],
                    ),
                  );
                },
              );
            },
          ),
        ],
      ),
    );
  }

  Map<String, Set<String>> _extractCompletedOperationKeys(
    List<QueryDocumentSnapshot<Map<String, dynamic>>> docs,
  ) {
    final result = <String, Set<String>>{};
    for (final doc in docs) {
      final data = doc.data();
      final reservationId = (data['reservationId'] ?? '').toString().trim();
      if (reservationId.isEmpty) {
        continue;
      }
      final operationId = (data['operationId'] ?? '').toString().trim();
      final operationName = (data['operationName'] ?? '').toString().trim();
      final keys = result.putIfAbsent(reservationId, () => <String>{});
      if (operationId.isNotEmpty) {
        keys.add('id:$operationId');
      }
      if (operationName.isNotEmpty) {
        keys.add('name:$operationName');
      }
    }
    return result;
  }

  bool _isOperationCompleted(
    _ReservationOperationData operation,
    Set<String> completedKeys,
  ) {
    final id = (operation.operationId ?? '').trim();
    if (id.isNotEmpty && completedKeys.contains('id:$id')) {
      return true;
    }
    final name = (operation.operationName ?? '').trim();
    if (name.isNotEmpty && completedKeys.contains('name:$name')) {
      return true;
    }
    return false;
  }

  bool _isReservationCompleted(
    _ReservationEntry entry,
    Map<String, Set<String>> completedByReservation,
  ) {
    if (entry.operations.isEmpty) {
      return false;
    }
    final completedKeys = completedByReservation[entry.id];
    if (completedKeys == null || completedKeys.isEmpty) {
      return false;
    }
    for (final operation in entry.operations) {
      if (!_isOperationCompleted(operation, completedKeys)) {
        return false;
      }
    }
    return true;
  }

  Widget _buildReservationCard(
    _ReservationEntry entry,
    Map<String, Set<String>> completedByReservation,
  ) {
    final theme = Theme.of(context);
    final dateLabel =
        entry.date != null ? DateFormat('dd.MM.yyyy').format(entry.date!) : null;
    final timeRange = entry.startMinutes != null && entry.endMinutes != null
        ? '${_formatMinutes(entry.startMinutes!)} - ${_formatMinutes(entry.endMinutes!)}'
        : null;
    final operations = entry.operations;
    final hasOperations = operations.isNotEmpty;
    final completedKeys = completedByReservation[entry.id] ?? <String>{};
    final showUpdated =
        entry.updatedAt != null || (entry.updatedByName?.isNotEmpty == true);
    final footerName = showUpdated ? entry.updatedByName : entry.createdByName;
    final footerDate =
        showUpdated ? _formatDateTime(entry.updatedAt) : _formatDateTime(entry.createdAt);
    final footerTitle = showUpdated ? 'Güncelleyen' : 'Oluşturan';
    final footerNameLabel =
        footerName?.isNotEmpty == true ? footerName! : 'Bilinmiyor';
    final footerDateLabel = footerDate ?? '-';
    final dateTimeLabel = [
      if (dateLabel != null) dateLabel,
      if (timeRange != null) timeRange,
    ].join(' • ');
    final locationLabel = entry.locationName?.isNotEmpty == true
        ? entry.locationName!
        : 'Mekan belirtilmedi';

    return Container(
      decoration: BoxDecoration(
        color: theme.colorScheme.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: theme.colorScheme.outlineVariant.withOpacity(0.6),
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(0.05),
            blurRadius: 12,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Text(
                    locationLabel,
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                if (_canUpdateReservation) ...[
                  IconButton(
                    tooltip: 'Güncelle',
                    onPressed: () => _openReservationUpdateForm(entry),
                    icon: const Icon(Icons.edit_outlined, size: 22),
                    visualDensity: VisualDensity.compact,
                  ),
                  IconButton(
                    tooltip: 'WhatsApp ile Gönder',
                    onPressed: () => _showReservationWhatsAppActions(entry),
                    icon: Image.asset(
                      'assets/icons/whatsapp.png',
                      width: 22,
                      height: 22,
                    ),
                    visualDensity: VisualDensity.compact,
                  ),
                  PopupMenuButton<_ReservationMenuAction>(
                    onSelected: (value) {
                      switch (value) {
                        case _ReservationMenuAction.delete:
                          _confirmDeleteReservation(entry);
                          break;
                      }
                    },
                    itemBuilder: (context) => const [
                      PopupMenuItem(
                        value: _ReservationMenuAction.delete,
                        child: Text('Sil'),
                      ),
                    ],
                    icon: const Icon(Icons.more_vert),
                  ),
                ],
              ],
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Icon(
                  Icons.event_outlined,
                  size: 16,
                  color: theme.colorScheme.onSurfaceVariant,
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    dateTimeLabel.isNotEmpty
                        ? dateTimeLabel
                        : 'Tarih ve saat belirtilmedi',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Text(
                  'İşlemler',
                  style: theme.textTheme.labelLarge?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const Spacer(),
                Text(
                  '${operations.length} işlem',
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            if (hasOperations)
              ...operations.asMap().entries.map((opEntry) {
                final opIndex = opEntry.key;
                final operation = opEntry.value;
                final operationName = operation.operationName?.isNotEmpty == true
                    ? operation.operationName!
                    : 'İşlem';
                final operationPackageName = (operation.packageName ?? '').trim();
                final operationPrice = operationPackageName.isNotEmpty
                    ? operationPackageName
                    : (_canViewPrice && operation.operationPrice != null
                        ? '${_formatPrice(operation.operationPrice!)} TL'
                        : '-');
                final assignedUserRaw =
                    operation.assignedUserName?.isNotEmpty == true
                        ? operation.assignedUserName!
                        : '';
                final assignedUser = assignedUserRaw.isNotEmpty
                    ? _shortenDisplayLabel(assignedUserRaw)
                    : 'Atanmadı';
                final note = operation.note?.trim() ?? '';
                final isCompleted = _isOperationCompleted(operation, completedKeys);
                final canExecute = _isOperationActionAllowed(operation);
                final mutedColor = theme.colorScheme.onSurfaceVariant.withOpacity(0.7);
                final textStyle = isCompleted
                    ? theme.textTheme.bodyMedium?.copyWith(color: mutedColor)
                    : theme.textTheme.bodyMedium;
                return Container(
                  margin: const EdgeInsets.only(bottom: 8),
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  decoration: BoxDecoration(
                    color: isCompleted
                        ? theme.colorScheme.surfaceVariant.withOpacity(0.18)
                        : theme.colorScheme.surfaceVariant.withOpacity(0.35),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: theme.colorScheme.outlineVariant.withOpacity(0.4),
                    ),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            flex: 3,
                            child: Text(
                              operationName,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: textStyle?.copyWith(
                                fontWeight:
                                    isCompleted ? FontWeight.w500 : FontWeight.w600,
                              ),
                            ),
                          ),
                          Expanded(
                            flex: 2,
                            child: Text(
                              operationPrice,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              textAlign: TextAlign.center,
                              style: textStyle,
                            ),
                          ),
                          Expanded(
                            flex: 2,
                            child: Text(
                              assignedUser,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: textStyle,
                            ),
                          ),
                          const SizedBox(width: 8),
                          IconButton(
                            tooltip: 'Fotoğraflar',
                            onPressed: () => _openOperationPhotoDialog(entry, operation),
                            icon: const Icon(Icons.photo_library_outlined),
                            iconSize: 20,
                            padding: EdgeInsets.zero,
                            visualDensity: VisualDensity.compact,
                            constraints: const BoxConstraints(
                              minWidth: 36,
                              minHeight: 36,
                            ),
                          ),
                          if (operation.malzemeKullan)
                            IconButton(
                              tooltip: 'Malzemeler',
                              onPressed: () => _openMalzemeDialog(entry, opIndex, operation.malzemeler),
                              icon: const Icon(Icons.science_outlined),
                              iconSize: 20,
                              padding: EdgeInsets.zero,
                              visualDensity: VisualDensity.compact,
                              constraints: const BoxConstraints(
                                minWidth: 36,
                                minHeight: 36,
                              ),
                            ),
                          IconButton(
                            tooltip: 'İşlem Yap',
                            onPressed: (!isCompleted && canExecute)
                                ? () => _openOperationExecutionDialog(entry, operation, opIndex)
                                : null,
                            icon: const Icon(Icons.check_circle_outline),
                            iconSize: 20,
                            padding: EdgeInsets.zero,
                            visualDensity: VisualDensity.compact,
                            constraints: const BoxConstraints(
                              minWidth: 36,
                              minHeight: 36,
                            ),
                          ),
                        ],
                      ),
                      if (note.isNotEmpty) ...[
                        const SizedBox(height: 6),
                        Text(
                          'Açıklama: $note',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ],
                  ),
                );
              })
            else
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                decoration: BoxDecoration(
                  color: theme.colorScheme.surfaceVariant.withOpacity(0.35),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: theme.colorScheme.outlineVariant.withOpacity(0.4),
                  ),
                ),
                child: Text(
                  'İşlem bilgisi bulunamadı.',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
            const SizedBox(height: 12),
            Divider(
              height: 1,
              color: theme.colorScheme.outlineVariant.withOpacity(0.4),
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: Text(
                    '$footerTitle: $footerNameLabel',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
                Text(
                  footerDateLabel,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  String _currentUserId() {
    return (user.data['uid'] ?? user.data['id'] ?? user.data['email'] ?? '')
        .toString()
        .trim();
  }

  String _getStudentDisplayName() {
    final data = _danisanData;
    if (data == null) return '';
    final first = (data['adi'] ?? '').toString().trim();
    final last = (data['soyadi'] ?? '').toString().trim();
    return [first, last].where((p) => p.isNotEmpty).join(' ');
  }

  String _currentUserShortName() {
    return (user.data['kisaad'] ?? '').toString().trim();
  }

  String _currentUserDisplayName() {
    return _resolveUserDisplayName(user.data).trim();
  }

  bool _isOperationActionAllowed(_ReservationOperationData operation) {
    if (_isManager) {
      return true;
    }
    final assignedId = (operation.assignedUserId ?? '').trim();
    final assignedName = (operation.assignedUserName ?? '').trim();
    final currentId = _currentUserId();
    final currentShort = _currentUserShortName();
    final currentName = _currentUserDisplayName();
    if (assignedId.isNotEmpty && currentId.isNotEmpty && assignedId == currentId) {
      return true;
    }
    if (assignedName.isNotEmpty && currentShort.isNotEmpty && assignedName == currentShort) {
      return true;
    }
    if (assignedName.isNotEmpty && currentName.isNotEmpty && assignedName == currentName) {
      return true;
    }
    return false;
  }

  _UserOption? _findUserOption(
    List<_UserOption> users, {
    String? id,
    String? name,
  }) {
    final trimmedId = (id ?? '').trim();
    if (trimmedId.isNotEmpty) {
      for (final user in users) {
        if (user.id == trimmedId) {
          return user;
        }
      }
    }
    final trimmedName = (name ?? '').trim();
    if (trimmedName.isNotEmpty) {
      for (final user in users) {
        if (user.shortLabel == trimmedName || user.displayName == trimmedName) {
          return user;
        }
      }
    }
    return null;
  }

  Future<void> _openOperationExecutionDialog(
    _ReservationEntry entry,
    _ReservationOperationData operation,
    int opIndex,
  ) async {
    if (!_isOperationActionAllowed(operation)) {
      return;
    }
    final parentContext = context;
    final kurumkodu = (kurum.data['kurumkodu'] ?? '').toString();
    final isAdmin = _isManager;
    final currentUserName = _currentUserDisplayName();
    final currentUserId = _currentUserId();
    final users = <_UserOption>[];
    if (isAdmin && kurumkodu.isNotEmpty) {
      users.addAll(await _fetchUserOptions(kurumkodu));
    }
    _UserOption? selectedUser = isAdmin
        ? _findUserOption(
              users,
              id: operation.assignedUserId,
              name: operation.assignedUserName,
            ) ??
            _findUserOption(users, id: currentUserId, name: currentUserName)
        : null;

    final isPackageOperation = operation.packageInstanceId?.isNotEmpty == true;
    final packageLabel = (operation.packageName ?? '').trim();
    final priceController = TextEditingController(
      text: isPackageOperation
          ? _formatPrice(0)
          : (operation.operationPrice != null ? _formatPrice(operation.operationPrice!) : ''),
    );
    final noteController = TextEditingController(text: operation.note ?? '');
    var isSaving = false;
    final execMalzemeler = <Map<String, dynamic>>[...operation.malzemeler];

    if (!mounted) return;
    final result = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) {
        final dateLabel = _formatDateTime(entry.date) ?? '-';
        final locationLabel =
            entry.locationName?.isNotEmpty == true ? entry.locationName! : '-';
        final assignedLabel = operation.assignedUserName?.isNotEmpty == true
            ? _shortenDisplayLabel(operation.assignedUserName!)
            : '-';
        return StatefulBuilder(
          builder: (context, setState) {
            return AlertDialog(
              title: const Text('İşlem Yap'),
              content: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      operation.operationName?.isNotEmpty == true
                          ? operation.operationName!
                          : 'İşlem',
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                    if (packageLabel.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text('Paket: $packageLabel'),
                    ],
                    const SizedBox(height: 6),
                    Text('Rezervasyon: $locationLabel • $dateLabel'),
                    const SizedBox(height: 12),
                    Text('Atanan: $assignedLabel'),
                    const SizedBox(height: 12),
                    if (isAdmin)
                      DropdownButtonFormField<_UserOption?>(
                        value: selectedUser,
                        items: [
                          const DropdownMenuItem<_UserOption?>(
                            value: null,
                            child: Text('İşlem yapan seç'),
                          ),
                          ...users.map(
                            (user) => DropdownMenuItem<_UserOption?>(
                              value: user,
                              child: Text(user.displayName),
                            ),
                          ),
                        ],
                        onChanged: isSaving
                            ? null
                            : (value) {
                                setState(() {
                                  selectedUser = value;
                                });
                              },
                        decoration: const InputDecoration(
                          labelText: 'İşlemi yapan',
                          border: OutlineInputBorder(),
                        ),
                        isExpanded: true,
                      )
                    else
                      TextFormField(
                        initialValue: currentUserName.isEmpty ? '-' : currentUserName,
                        enabled: false,
                        decoration: const InputDecoration(
                          labelText: 'İşlemi yapan',
                          border: OutlineInputBorder(),
                        ),
                      ),
                    const SizedBox(height: 12),
                    TextFormField(
                      controller: priceController,
                      enabled: !isPackageOperation && _canUpdatePrice && !isSaving,
                      keyboardType:
                          const TextInputType.numberWithOptions(decimal: true),
                      decoration: const InputDecoration(
                        labelText: 'Fiyat (TL)',
                        border: OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextFormField(
                      controller: noteController,
                      enabled: !isSaving,
                      decoration: const InputDecoration(
                        labelText: 'Açıklama (opsiyonel)',
                        border: OutlineInputBorder(),
                      ),
                      minLines: 2,
                      maxLines: 3,
                    ),
                    if (operation.malzemeKullan) ...[
                      const SizedBox(height: 12),
                      const Divider(),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(
                            'Kullanılacak Malzemeler',
                            style: Theme.of(context).textTheme.labelLarge,
                          ),
                          TextButton.icon(
                            icon: const Icon(Icons.add, size: 16),
                            label: const Text('Ekle'),
                            style: TextButton.styleFrom(
                              visualDensity: VisualDensity.compact,
                              padding: const EdgeInsets.symmetric(horizontal: 8),
                            ),
                            onPressed: isSaving
                                ? null
                                : () async {
                                    final kurumkodu2 = (kurum.data['kurumkodu'] ?? '').toString();
                                    if (kurumkodu2.isEmpty) return;
                                    try {
                                      final snap = await FirebaseFirestore.instance
                                          .collection('kurumlar')
                                          .doc(kurumkodu2)
                                          .collection('tuketimUrunler')
                                          .orderBy('ad')
                                          .get();
                                      final urunler2 = snap.docs
                                          .map((d) {
                                            final dd = d.data();
                                            return <String, dynamic>{
                                              'id': d.id,
                                              'ad': (dd['ad'] ?? '').toString(),
                                              'cikisUnit': (dd['cikisUnit'] ?? '').toString(),
                                              'icerikMiktari': dd['icerikMiktari'] is num
                                                  ? (dd['icerikMiktari'] as num).toDouble()
                                                  : 1.0,
                                            };
                                          })
                                          .where((u) => (u['ad'] as String).isNotEmpty)
                                          .toList();
                                      if (!mounted || urunler2.isEmpty) return;
                                      Map<String, dynamic>? sel = urunler2.first;
                                      final qCtrl = TextEditingController();
                                      if (!mounted) return;
                                      final res = await showDialog<Map<String, dynamic>>(
                                        context: context,
                                        builder: (ic) => StatefulBuilder(
                                          builder: (ic2, setInner2) => AlertDialog(
                                            title: const Text('Malzeme Ekle'),
                                            content: Column(
                                              mainAxisSize: MainAxisSize.min,
                                              children: [
                                                DropdownButtonFormField<Map<String, dynamic>>(
                                                  value: sel,
                                                  items: urunler2
                                                      .map((u) => DropdownMenuItem(
                                                            value: u,
                                                            child: Text(u['ad'] as String),
                                                          ))
                                                      .toList(),
                                                  onChanged: (v) => setInner2(() => sel = v),
                                                  decoration: const InputDecoration(
                                                    labelText: 'Malzeme',
                                                    border: OutlineInputBorder(),
                                                  ),
                                                ),
                                                const SizedBox(height: 12),
                                                TextField(
                                                  controller: qCtrl,
                                                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                                                  decoration: InputDecoration(
                                                    labelText: 'Miktar',
                                                    suffixText: sel?['cikisUnit']?.toString() ?? '',
                                                    border: const OutlineInputBorder(),
                                                  ),
                                                ),
                                              ],
                                            ),
                                            actions: [
                                              TextButton(
                                                onPressed: () => Navigator.of(ic).pop(),
                                                child: const Text('İptal'),
                                              ),
                                              ElevatedButton(
                                                onPressed: () {
                                                  if (sel == null) return;
                                                  final qty = double.tryParse(
                                                      qCtrl.text.trim().replaceAll(',', '.'));
                                                  if (qty == null || qty <= 0) return;
                                                  qCtrl.dispose();
                                                  Navigator.of(ic).pop(<String, dynamic>{
                                                    'urunId': sel!['id'],
                                                    'urunAdi': sel!['ad'],
                                                    'cikisUnit': sel!['cikisUnit'],
                                                    'icerikMiktari': sel!['icerikMiktari'],
                                                    'miktar': qty,
                                                  });
                                                },
                                                child: const Text('Ekle'),
                                              ),
                                            ],
                                          ),
                                        ),
                                      );
                                      if (res != null) setState(() => execMalzemeler.add(res));
                                    } catch (_) {}
                                  },
                          ),
                        ],
                      ),
                      if (execMalzemeler.isEmpty)
                        Text(
                          'Malzeme eklenmemiş.',
                          style: Theme.of(context).textTheme.bodySmall?.copyWith(
                                color: Theme.of(context).colorScheme.onSurfaceVariant,
                              ),
                        )
                      else
                        ...execMalzemeler.asMap().entries.map((e) {
                          final idx = e.key;
                          final m = e.value;
                          final mStr = m['miktar'] is num
                              ? (m['miktar'] as num).toStringAsFixed(2)
                              : '-';
                          final unit = (m['cikisUnit'] ?? '').toString();
                          return ListTile(
                            contentPadding: EdgeInsets.zero,
                            dense: true,
                            title: Text((m['urunAdi'] ?? '').toString()),
                            subtitle: Text('$mStr $unit'),
                            trailing: IconButton(
                              icon: const Icon(Icons.remove_circle_outline),
                              iconSize: 18,
                              visualDensity: VisualDensity.compact,
                              padding: EdgeInsets.zero,
                              onPressed: isSaving
                                  ? null
                                  : () => setState(() => execMalzemeler.removeAt(idx)),
                            ),
                          );
                        }),
                    ],
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: isSaving ? null : () => Navigator.of(context).pop(),
                  child: const Text('Vazgeç'),
                ),
                FilledButton(
                  onPressed: isSaving
                      ? null
                      : () async {
                          final rawPrice = priceController.text.trim();
                          final double? price = isPackageOperation
                              ? 0.0
                              : _tryParsePrice(rawPrice, emptyAsZero: true);
                          if (!isPackageOperation &&
                              (price == null || price < 0)) {
                            if (mounted) {
                              ScaffoldMessenger.of(parentContext).showSnackBar(
                                const SnackBar(
                                  content: Text('Fiyat boş, 0 veya pozitif bir değer olmalı.'),
                                ),
                              );
                            }
                            return;
                          }
                          final resolvedPrice = price ?? 0.0;
                          setState(() {
                            isSaving = true;
                          });
                          final performerId = isAdmin
                              ? (selectedUser?.id ?? currentUserId)
                              : currentUserId;
                          final rawPerformerName = isAdmin
                              ? (selectedUser?.shortLabel ?? currentUserName)
                              : currentUserName;
                          final performerName = _shortenDisplayLabel(rawPerformerName);
                          final saved = await _completeReservationOperation(
                            entry: entry,
                            operation: operation,
                            price: resolvedPrice,
                            performedById: performerId,
                            performedByName:
                                performerName.isNotEmpty ? performerName : rawPerformerName,
                            note: noteController.text.trim(),
                            malzemeler: List<Map<String, dynamic>>.from(execMalzemeler),
                          );
                          if (!mounted || !dialogContext.mounted) {
                            return;
                          }
                          if (saved) {
                            Navigator.of(dialogContext).pop(true);
                            return;
                          }
                          setState(() {
                            isSaving = false;
                          });
                        },
                  child: isSaving
                      ? const SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Text('Tamamladı'),
                ),
              ],
            );
          },
        );
      },
    );

    await _disposeControllers([priceController, noteController]);

    if (result == true && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('İşlem kaydedildi.')),
      );
    }
  }

  Future<bool> _completeReservationOperation({
    required _ReservationEntry entry,
    required _ReservationOperationData operation,
    required double price,
    required String performedById,
    required String performedByName,
    required String note,
    List<Map<String, dynamic>> malzemeler = const [],
  }) async {
    final kurumkodu = (kurum.data['kurumkodu'] ?? '').toString();
    if (kurumkodu.isEmpty) {
      return false;
    }

    final completionKey = base64Url.encode(utf8.encode(jsonEncode([
      entry.id, operation.operationId, operation.packageInstanceId,
    ])));
    final operationsRef = _danisanDoc.collection('islemler').doc('reservation_$completionKey');
    final isPackageOperation = operation.packageInstanceId?.isNotEmpty == true;
    final packageRef = isPackageOperation
        ? _studentPackageCollection.doc(operation.packageInstanceId)
        : null;
    final payload = <String, dynamic>{
      'reservationId': entry.id,
      'locationName': entry.locationName,
      'operationId': operation.operationId,
      'operationName': operation.operationName,
      'operationCategoryId': operation.operationCategoryId,
      'operationCategoryName': operation.operationCategoryName,
      'operationPrice': isPackageOperation ? 0 : price,
      'assignedUserId': operation.assignedUserId,
      'assignedUserName': operation.assignedUserName,
      'performedById': performedById,
      'performedByName': performedByName,
      'note': note,
      'kurumId': (kurum.data['kurumkodu'] ?? '').toString(),
      'entryType': 'reservation',
      'completedAt': FieldValue.serverTimestamp(),
      if (isPackageOperation) 'paketId': operation.packageInstanceId,
      if (isPackageOperation) 'paketKodu': operation.packageCode,
      if (isPackageOperation) 'paketAdi': operation.packageName,
    };
    if (entry.date != null) {
      payload['reservationDate'] = Timestamp.fromDate(entry.date!);
    }

    try {
      final quantities = groupMaterialQuantities(malzemeler);
      final institutionRef = FirebaseFirestore.instance.collection('kurumlar').doc(kurumkodu);
      // Recognize completions created before deterministic operation IDs.
      final previous = await _danisanDoc.collection('islemler')
          .where('reservationId', isEqualTo: entry.id).get();
      if (previous.docs.any((doc) =>
          doc.data()['operationId'] == operation.operationId &&
          (doc.data()['paketId'] ?? '') == (operation.packageInstanceId ?? ''))) return true;
      final created = await FirebaseFirestore.instance.runTransaction<bool>((transaction) async {
        final existing = await transaction.get(operationsRef);
        if (existing.exists) return false;
        Map<String, dynamic>? packageUpdate;
        if (packageRef != null) {
          final packageSnapshot = await transaction.get(packageRef);
          if (!packageSnapshot.exists) throw StateError('Paket bulunamadı.');
          packageUpdate = _buildPackageUsageUpdate(packageSnapshot.data() ?? {}, operation.operationId);
          if (packageUpdate == null) throw StateError('Paketin bu işlem için kalan seansı bulunmuyor.');
        }
        final products = <String, Map<String, dynamic>>{};
        final stockUpdates = <String, double>{};
        // Complete every read before any writes, including package and all products.
        for (final material in quantities.entries) {
          final productRef = institutionRef.collection('tuketimUrunler').doc(material.key);
          final snapshot = await transaction.get(productRef);
          if (!snapshot.exists) throw StateError('Kullanılan malzeme bulunamadı.');
          final data = snapshot.data()!;
          final stock = (data['stok'] as num?)?.toDouble() ?? 0;
          final content = (data['icerikMiktari'] as num?)?.toDouble() ?? 1;
          stockUpdates[material.key] = stockAfterConsumption(
            stock: stock, quantity: material.value, contentQuantity: content,
          );
          products[material.key] = data;
        }
        transaction.set(operationsRef, payload);
        transaction.update(_danisanDoc, {
          if (!isPackageOperation) 'bakiye': FieldValue.increment(price),
          'sonislemtarihi': FieldValue.serverTimestamp(),
        });
        if (packageRef != null && packageUpdate != null) {
          transaction.update(packageRef, packageUpdate);
        }
        for (final material in quantities.entries) {
          final data = products[material.key]!;
          final content = (data['icerikMiktari'] as num?)?.toDouble() ?? 1;
          final movementId = base64Url.encode(utf8.encode(jsonEncode([operationsRef.id, material.key])));
          transaction.update(institutionRef.collection('tuketimUrunler').doc(material.key), {
            'stok': stockUpdates[material.key],
            'updatedAt': FieldValue.serverTimestamp(),
          });
          transaction.set(institutionRef.collection('tuketimHareketleri').doc(movementId), {
            'urunId': material.key,
            'urunAdi': (data['ad'] ?? '').toString(),
            'cikisUnit': (data['cikisUnit'] ?? '').toString(),
            'icerikMiktari': content,
            'cikisMiktar': material.value,
            'girisDusum': material.value / content,
            'tip': 'tuketim',
            'operationRecordId': operationsRef.id,
            'reservationId': entry.id,
            'note': 'İşlem: ${operation.operationName ?? ''}',
            'createdAt': FieldValue.serverTimestamp(),
            'createdById': performedById,
            'createdByName': performedByName,
          });
        }
        return true;
      });
      if (!created) return true;
      if (mounted && _danisanData != null) {
        setState(() {
          final currentBalance = _parsePriceValue(_danisanData?['bakiye']);
          _danisanData = {
            ...?_danisanData,
            if (!isPackageOperation) 'bakiye': currentBalance + price,
            'sonislemtarihi': Timestamp.now(),
          };
        });
      }
      return true;
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('İşlem kaydedilemedi: $error')),
        );
      }
      return false;
    }
  }

  Future<void> _handleAddReservation(Map<String, dynamic> data) async {
    if (!_canCreateReservation) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Bu işlem için yetkiniz yok.')),
        );
      }
      return;
    }
    final selection = await _openReservationTable();
    if (!mounted || selection == null) {
      return;
    }
    await _showReservationForm(selection, data);
  }

  Future<void> _blockSelectedSlots({
    required DateTime day,
    required _MekanOption location,
    required Set<int> slots,
    required int intervalMinutes,
  }) async {
    if (slots.isEmpty) return;
    final sorted = slots.toList()..sort();
    final startMinutes = sorted.first;
    final endMinutes = sorted.last + intervalMinutes;
    final slotDateTime = DateTime(day.year, day.month, day.day)
        .add(Duration(minutes: startMinutes));
    await AdminReservationService().save(orgId: (kurum.data['kurumkodu'] ?? '').toString(), customerId: '__blocked__', reservationId: _reservationCollection.doc().id, update: false, action: 'block', payload: {
      'date': Timestamp.fromDate(slotDateTime),
      'startMinutes': startMinutes,
      'endMinutes': endMinutes,
      'locationName': location.name,
      'locationId': location.id,
      'customerId': '__blocked__',
      'customerName': 'Kapalı',
      'status': 'blocked',
      'createdAt': FieldValue.serverTimestamp(),
    });
  }

  Future<_ReservationSelection?> _openReservationTable() async {
    final parentContext = context;
    final kurumkodu = (kurum.data['kurumkodu'] ?? '').toString();
    if (kurumkodu.isEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Kurum bilgisi bulunamadı.')),
        );
      }
      return null;
    }

    final locations = await _fetchMekanOptions(kurumkodu);
    if (!mounted) {
      return null;
    }
    if (locations.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Rezervasyon için mekan bulunamadı.')),
      );
      return null;
    }

    final sessionHours =
        _asMap(_asMap(kurum.data['settings'])['sessionHours']);
    var selectedDay = DateUtils.dateOnly(DateTime.now());
    String? selectedLocationId;
    _MekanOption? selectedLocation;
    final selectedSlots = <int>{};
    _ReservationSlot? blockedSelection;

    return showDialog<_ReservationSelection>(
      context: context,
      builder: (dialogContext) {
        return StatefulBuilder(
          builder: (dialogContext, setState) {
            final dayStart = DateTime(
              selectedDay.year,
              selectedDay.month,
              selectedDay.day,
            );
            final sessionConfig =
                _resolveSessionHours(sessionHours, selectedDay);
            final dayEnd =
                dayStart.add(Duration(minutes: sessionConfig.endMinutes));
            Query<Map<String, dynamic>> query = _reservationCollection
                .where('date', isGreaterThanOrEqualTo: Timestamp.fromDate(dayStart))
                .where('date', isLessThan: Timestamp.fromDate(dayEnd));
            if (!_canViewAllReservations) {
              final currentUserId = _currentUserId();
              query = query.where(
                'assignedUserId',
                isEqualTo: currentUserId.isNotEmpty ? currentUserId : '__none__',
              );
            }
            final stream = query.snapshots();

            return Dialog(
              insetPadding: const EdgeInsets.all(16),
              child: SizedBox(
                width: MediaQuery.of(context).size.width * 0.95,
                height: MediaQuery.of(context).size.height * 0.85,
                child: Column(
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 12, 8, 8),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              'Rezervasyon Tablosu',
                              style: Theme.of(context)
                                  .textTheme
                                  .titleMedium
                                  ?.copyWith(fontWeight: FontWeight.w700),
                            ),
                          ),
                          IconButton(
                            onPressed: () => Navigator.of(context).pop(),
                            icon: const Icon(Icons.close),
                            tooltip: 'Kapat',
                          ),
                        ],
                      ),
                    ),
                    Expanded(
                      child: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
                        stream: stream,
                        builder: (context, snapshot) {
                          if (snapshot.hasError) {
                            return const Center(
                              child: Text('Rezervasyonlar yüklenemedi.'),
                            );
                          }
                          if (!snapshot.hasData) {
                            return const Center(
                              child: CircularProgressIndicator(),
                            );
                          }

                          final reservations = snapshot.data!.docs
                              .map((doc) => _ReservationSlot.fromSnapshot(doc))
                              .toList();
                          _ReservationSelection? selection;
                          if (selectedLocation != null && selectedSlots.isNotEmpty) {
                            final sortedSlots = selectedSlots.toList()..sort();
                            selection = _ReservationSelection(
                              day: selectedDay,
                              location: selectedLocation!,
                              startMinutes: sortedSlots.first,
                              endMinutes:
                                  sortedSlots.last + sessionConfig.intervalMinutes,
                            );
                          }

                          return Column(
                            children: [
                              Expanded(
                                child: _ReservationTable(
                                  selectedDay: selectedDay,
                                  locations: locations,
                                  reservations: reservations,
                                  sessionHours: sessionHours,
                                  selectedLocationId: selectedLocationId,
                                  selectedSlots: selectedSlots,
                                  onDayChanged: (day) {
                                    setState(() {
                                      selectedDay = DateUtils.dateOnly(day);
                                      selectedLocationId = null;
                                      selectedLocation = null;
                                      selectedSlots.clear();
                                    });
                                  },
                                  onSlotTapped: (location, startMinutes) {
                                    setState(() {
                                      blockedSelection = null;
                                      if (selectedLocationId != location.id) {
                                        selectedLocationId = location.id;
                                        selectedLocation = location;
                                        selectedSlots
                                          ..clear()
                                          ..add(startMinutes);
                                        return;
                                      }
                                      if (selectedSlots.contains(startMinutes)) {
                                        selectedSlots.remove(startMinutes);
                                        if (selectedSlots.isEmpty) {
                                          selectedLocationId = null;
                                          selectedLocation = null;
                                        }
                                      } else {
                                        selectedSlots.add(startMinutes);
                                      }
                                    });
                                  },
                                  onReservationTap: (reservation) {
                                    Navigator.of(dialogContext).pop();
                                    if (!mounted) {
                                      return;
                                    }
                                    final customerId = reservation.customerId;
                                    if (customerId.isEmpty) {
                                      ScaffoldMessenger.of(parentContext).showSnackBar(
                                        const SnackBar(
                                          content: Text('Müşteri bilgisi bulunamadı.'),
                                        ),
                                      );
                                      return;
                                    }
                                    Navigator.of(parentContext).push(
                                      MaterialPageRoute(
                                        builder: (_) => DanisanProfil(id: customerId),
                                      ),
                                    );
                                  },
                                  canBlock: _canCreateReservation,
                                  blockedSelectionId: blockedSelection?.id,
                                  onBlockedCellTap: (reservation) {
                                    setState(() {
                                      selectedLocationId = null;
                                      selectedLocation = null;
                                      selectedSlots.clear();
                                      blockedSelection =
                                          blockedSelection?.id == reservation.id
                                              ? null
                                              : reservation;
                                    });
                                  },
                                ),
                              ),
                              // Bottom action bar
                              Builder(builder: (context) {
                                final theme = Theme.of(context);
                                final hasEmptySelection = selectedSlots.isNotEmpty;
                                final hasBlockedSelection = blockedSelection != null;
                                final anySelection = hasEmptySelection || hasBlockedSelection;
                                String statusText;
                                if (hasBlockedSelection) {
                                  statusText =
                                      '${blockedSelection!.locationName} • '
                                      '${DateFormat('dd.MM.yyyy').format(selectedDay)} • '
                                      '${_formatMinutes(blockedSelection!.startMinutes)} - '
                                      '${_formatMinutes(blockedSelection!.endMinutes)} '
                                      '→ Kapalı';
                                } else if (selection != null) {
                                  statusText =
                                      '${selection.location.name} • '
                                      '${DateFormat('dd.MM.yyyy').format(selection.day)} • '
                                      '${_formatMinutes(selection.startMinutes)} - '
                                      '${_formatMinutes(selection.endMinutes)}';
                                } else {
                                  statusText = 'Rezervasyon için bir hücre seçin.';
                                }
                                return Container(
                                  decoration: BoxDecoration(
                                    color: theme.colorScheme.surface,
                                    border: Border(
                                      top: BorderSide(
                                        color: theme.colorScheme.outlineVariant,
                                        width: 0.6,
                                      ),
                                    ),
                                  ),
                                  padding: const EdgeInsets.fromLTRB(16, 8, 12, 12),
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.stretch,
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Text(
                                        statusText,
                                        style: theme.textTheme.bodySmall?.copyWith(
                                          color: hasBlockedSelection
                                              ? theme.colorScheme.error
                                              : theme.colorScheme.onSurfaceVariant,
                                        ),
                                      ),
                                      const SizedBox(height: 8),
                                      Row(
                                        mainAxisAlignment: MainAxisAlignment.end,
                                        children: [
                                          if (anySelection)
                                            TextButton(
                                              onPressed: () {
                                                setState(() {
                                                  selectedLocationId = null;
                                                  selectedLocation = null;
                                                  selectedSlots.clear();
                                                  blockedSelection = null;
                                                });
                                              },
                                              child: const Text('Temizle'),
                                            ),
                                          if (hasBlockedSelection && _canCreateReservation) ...[
                                            const SizedBox(width: 8),
                                            FilledButton.icon(
                                              style: FilledButton.styleFrom(
                                                backgroundColor:
                                                    theme.colorScheme.errorContainer,
                                                foregroundColor:
                                                    theme.colorScheme.onErrorContainer,
                                              ),
                                              onPressed: () async {
                                                final id = blockedSelection!.id;
                                                final messenger =
                                                    ScaffoldMessenger.of(context);
                                                setState(() => blockedSelection = null);
                                                await AdminReservationService().save(orgId: (kurum.data['kurumkodu'] ?? '').toString(), customerId: '', reservationId: id, update: true, payload: {}, action: 'remove');
                                                if (mounted) {
                                                  messenger.showSnackBar(
                                                    const SnackBar(
                                                      content: Text('Saat randevulara açıldı.'),
                                                    ),
                                                  );
                                                }
                                              },
                                              icon: const Icon(Icons.lock_open_rounded, size: 16),
                                              label: const Text('Aç'),
                                            ),
                                          ],
                                          if (hasEmptySelection && _canCreateReservation) ...[
                                            const SizedBox(width: 8),
                                            OutlinedButton.icon(
                                              onPressed: () async {
                                                final sortedSlots =
                                                    selectedSlots.toList()..sort();
                                                final messenger =
                                                    ScaffoldMessenger.of(context);
                                                await _blockSelectedSlots(
                                                  day: selectedDay,
                                                  location: selectedLocation!,
                                                  slots: selectedSlots,
                                                  intervalMinutes:
                                                      sessionConfig.intervalMinutes,
                                                );
                                                setState(() {
                                                  selectedLocationId = null;
                                                  selectedLocation = null;
                                                  selectedSlots.clear();
                                                });
                                                if (mounted) {
                                                  messenger.showSnackBar(
                                                    SnackBar(
                                                      content: Text(
                                                        '${_formatMinutes(sortedSlots.first)} - '
                                                        '${_formatMinutes(sortedSlots.last + sessionConfig.intervalMinutes)} arası kapatıldı.',
                                                      ),
                                                    ),
                                                  );
                                                }
                                              },
                                              icon: const Icon(Icons.lock_outline_rounded,
                                                  size: 16),
                                              label: const Text('Kapat'),
                                            ),
                                          ],
                                          if (hasEmptySelection) ...[
                                            const SizedBox(width: 8),
                                            FilledButton(
                                              onPressed: selection == null
                                                  ? null
                                                  : () =>
                                                      Navigator.of(context).pop(selection),
                                              child: const Text('Devam Et'),
                                            ),
                                          ],
                                        ],
                                      ),
                                    ],
                                  ),
                                );
                              }),
                            ],
                          );
                        },
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  Future<void> _openMalzemeDialog(
    _ReservationEntry entry,
    int opIndex,
    List<Map<String, dynamic>> initialMalzemeler,
  ) async {
    final kurumkodu = (kurum.data['kurumkodu'] ?? '').toString();
    if (kurumkodu.isEmpty) return;

    List<Map<String, dynamic>> urunler = [];
    try {
      final snap = await FirebaseFirestore.instance
          .collection('kurumlar')
          .doc(kurumkodu)
          .collection('tuketimUrunler')
          .orderBy('ad')
          .get();
      urunler = snap.docs.map((d) {
        final data = d.data();
        return <String, dynamic>{
          'id': d.id,
          'ad': (data['ad'] ?? '').toString(),
          'cikisUnit': (data['cikisUnit'] ?? '').toString(),
          'icerikMiktari': data['icerikMiktari'] is num
              ? (data['icerikMiktari'] as num).toDouble()
              : 1.0,
        };
      }).where((u) => (u['ad'] as String).isNotEmpty).toList();
    } catch (_) {}

    if (!mounted) return;

    await showDialog<void>(
      context: context,
      builder: (dialogCtx) {
        final malzemeler = <Map<String, dynamic>>[...initialMalzemeler];
        bool isSaving = false;

        return StatefulBuilder(
          builder: (ctx, setDlg) => AlertDialog(
            title: const Text('Malzemeler'),
            content: SizedBox(
              width: 400,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (malzemeler.isEmpty)
                      const Text('Malzeme eklenmemiş.')
                    else
                      ...malzemeler.asMap().entries.map((e) {
                        final idx = e.key;
                        final m = e.value;
                        final miktarStr = m['miktar'] is num
                            ? (m['miktar'] as num).toStringAsFixed(2)
                            : '-';
                        final unit = (m['cikisUnit'] ?? '').toString();
                        return ListTile(
                          contentPadding: EdgeInsets.zero,
                          dense: true,
                          title: Text((m['urunAdi'] ?? '').toString()),
                          subtitle: Text('$miktarStr $unit'),
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              IconButton(
                                icon: const Icon(Icons.edit_outlined),
                                iconSize: 18,
                                visualDensity: VisualDensity.compact,
                                padding: EdgeInsets.zero,
                                onPressed: isSaving
                                    ? null
                                    : () async {
                                        final qtyCtrl = TextEditingController(
                                          text: m['miktar'] is num
                                              ? (m['miktar'] as num).toStringAsFixed(2)
                                              : '',
                                        );
                                        final newQty = await showDialog<double>(
                                          context: ctx,
                                          builder: (ic) => AlertDialog(
                                            title: Text((m['urunAdi'] ?? '').toString()),
                                            content: TextField(
                                              controller: qtyCtrl,
                                              keyboardType: const TextInputType.numberWithOptions(decimal: true),
                                              autofocus: true,
                                              decoration: InputDecoration(
                                                labelText: 'Miktar',
                                                suffixText: unit,
                                                border: const OutlineInputBorder(),
                                              ),
                                            ),
                                            actions: [
                                              TextButton(
                                                onPressed: () => Navigator.of(ic).pop(),
                                                child: const Text('İptal'),
                                              ),
                                              ElevatedButton(
                                                onPressed: () {
                                                  final val = double.tryParse(
                                                      qtyCtrl.text.trim().replaceAll(',', '.'));
                                                  qtyCtrl.dispose();
                                                  Navigator.of(ic).pop(val);
                                                },
                                                child: const Text('Kaydet'),
                                              ),
                                            ],
                                          ),
                                        );
                                        if (newQty != null && newQty > 0) {
                                          setDlg(() => malzemeler[idx] = {...m, 'miktar': newQty});
                                        }
                                      },
                              ),
                              IconButton(
                                icon: const Icon(Icons.remove_circle_outline),
                                iconSize: 18,
                                visualDensity: VisualDensity.compact,
                                padding: EdgeInsets.zero,
                                onPressed: isSaving
                                    ? null
                                    : () => setDlg(() => malzemeler.removeAt(idx)),
                              ),
                            ],
                          ),
                        );
                      }),
                    const SizedBox(height: 8),
                    if (urunler.isNotEmpty)
                      TextButton.icon(
                        icon: const Icon(Icons.add, size: 18),
                        label: const Text('Malzeme Ekle'),
                        onPressed: isSaving
                            ? null
                            : () async {
                                Map<String, dynamic>? selected = urunler.first;
                                final qtyCtrl = TextEditingController();
                                final result = await showDialog<Map<String, dynamic>>(
                                  context: ctx,
                                  builder: (ic) => StatefulBuilder(
                                    builder: (ic2, setInner) => AlertDialog(
                                      title: const Text('Malzeme Ekle'),
                                      content: Column(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          DropdownButtonFormField<Map<String, dynamic>>(
                                            value: selected,
                                            items: urunler
                                                .map((u) => DropdownMenuItem(
                                                      value: u,
                                                      child: Text(u['ad'] as String),
                                                    ))
                                                .toList(),
                                            onChanged: (v) => setInner(() => selected = v),
                                            decoration: const InputDecoration(
                                              labelText: 'Malzeme',
                                              border: OutlineInputBorder(),
                                            ),
                                          ),
                                          const SizedBox(height: 12),
                                          TextField(
                                            controller: qtyCtrl,
                                            keyboardType: const TextInputType.numberWithOptions(decimal: true),
                                            decoration: InputDecoration(
                                              labelText: 'Miktar',
                                              suffixText: selected?['cikisUnit']?.toString() ?? '',
                                              border: const OutlineInputBorder(),
                                            ),
                                          ),
                                        ],
                                      ),
                                      actions: [
                                        TextButton(
                                          onPressed: () => Navigator.of(ic).pop(),
                                          child: const Text('İptal'),
                                        ),
                                        ElevatedButton(
                                          onPressed: () {
                                            if (selected == null) return;
                                            final qty = double.tryParse(
                                                qtyCtrl.text.trim().replaceAll(',', '.'));
                                            if (qty == null || qty <= 0) return;
                                            qtyCtrl.dispose();
                                            Navigator.of(ic).pop(<String, dynamic>{
                                              'urunId': selected!['id'],
                                              'urunAdi': selected!['ad'],
                                              'cikisUnit': selected!['cikisUnit'],
                                              'icerikMiktari': selected!['icerikMiktari'],
                                              'miktar': qty,
                                            });
                                          },
                                          child: const Text('Ekle'),
                                        ),
                                      ],
                                    ),
                                  ),
                                );
                                if (result != null) setDlg(() => malzemeler.add(result));
                              },
                      ),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: isSaving ? null : () => Navigator.of(dialogCtx).pop(),
                child: const Text('Vazgeç'),
              ),
              FilledButton(
                onPressed: isSaving
                    ? null
                    : () async {
                        setDlg(() => isSaving = true);
                        try {
                          final operation = entry.operations[opIndex];
                          await AdminReservationService().save(
                            orgId: kurumkodu, customerId: widget.id, reservationId: entry.id,
                            update: true, materialsOnly: true,
                            payload: {
                              'opIndex': opIndex,
                              'operationId': operation.operationId ?? '',
                              'paketId': operation.packageInstanceId ?? '',
                              'malzemeler': List<Map<String, dynamic>>.from(malzemeler),
                            },
                          );
                          if (dialogCtx.mounted) Navigator.of(dialogCtx).pop();
                        } catch (e) {
                          if (mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(content: Text('Malzemeler kaydedilemedi: $e')),
                            );
                          }
                          setDlg(() => isSaving = false);
                        }
                      },
                child: isSaving
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Text('Kaydet'),
              ),
            ],
          ),
        );
      },
    );
  }

  void _openOperationPhotoDialog(
    _ReservationEntry entry,
    _ReservationOperationData operation,
  ) {
    final operationKey = _buildOperationPhotoKey(operation);
    final operationId = (operation.operationId ?? '').trim();
    final operationPathId = operationId.isNotEmpty ? operationId : operationKey;
    showDialog<void>(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          title: Text(operation.operationName?.isNotEmpty == true
              ? operation.operationName!
              : 'İşlem Fotoğrafları'),
          content: SizedBox(
            width: 520,
            height: 360,
            child: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
              stream: _operationPhotoCollection(operationPathId)
                  .orderBy('createdAt', descending: true)
                  .snapshots(),
              builder: (context, snapshot) {
                if (snapshot.hasError) {
                  return const Text('Fotoğraflar yüklenemedi.');
                }
                if (!snapshot.hasData) {
                  return const Center(child: CircularProgressIndicator());
                }
                final docs = snapshot.data!.docs;
                debugPrint(
                  '[Photo] operation photos loaded opId=$operationPathId count=${docs.length}',
                );
                if (docs.isEmpty) {
                  return const Text('Henüz fotoğraf bulunmuyor.');
                }
                return GridView.builder(
                  shrinkWrap: true,
                  itemCount: docs.length,
                  gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: 3,
                    mainAxisSpacing: 8,
                    crossAxisSpacing: 8,
                  ),
                  itemBuilder: (context, index) {
                    final doc = docs[index];
                    final data = doc.data();
                    final url = (data['url'] ?? '').toString().trim();
                    final storagePath = (data['storagePath'] ?? '').toString().trim();
                    debugPrint(
                      '[Photo] reservation op doc id=${doc.id} url=$url storagePath=$storagePath',
                    );
                    if (url.isEmpty) {
                      return const SizedBox.shrink();
                    }
                    return ClipRRect(
                      borderRadius: BorderRadius.circular(10),
                      child: Material(
                        color: Colors.transparent,
                        child: InkWell(
                          onTap: () => _openPhotoPreviewDialog(url),
                          child: FutureBuilder<_ResolvedStorageImage?>(
                            future: _resolveStorageImage(
                              storagePath: storagePath,
                              fallbackUrl: url,
                            ),
                            builder: (context, snapshot) {
                              if (snapshot.connectionState == ConnectionState.waiting) {
                                return const Center(
                                  child: CircularProgressIndicator(),
                                );
                              }
                              final resolved = snapshot.data;
                              if (resolved == null ||
                                  ((resolved.bytes == null || resolved.bytes!.isEmpty) &&
                                      (resolved.url == null || resolved.url!.trim().isEmpty))) {
                                return const Center(
                                  child: Icon(Icons.broken_image_outlined),
                                );
                              }
                              if (resolved.bytes != null && resolved.bytes!.isNotEmpty) {
                                return Image.memory(
                                  resolved.bytes!,
                                  fit: BoxFit.cover,
                                );
                              }
                              final resolvedUrl = resolved.url!.trim();
                              return Image.network(
                                resolvedUrl,
                                fit: BoxFit.cover,
                                errorBuilder: (_, error, stackTrace) {
                                  debugPrint(
                                    '[Photo] reservation op image error url=$resolvedUrl error=$error',
                                  );
                                  return const Center(
                                    child: Icon(Icons.broken_image_outlined),
                                  );
                                },
                              );
                            },
                          ),
                        ),
                      ),
                    );
                  },
                );
              },
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: const Text('Kapat'),
            ),
            FilledButton.icon(
              onPressed: _canUpdateReservation
                  ? () => _showOperationPhotoSourceSheet(entry, operation)
                  : null,
              icon: const Icon(Icons.add_a_photo_outlined),
              label: const Text('Fotoğraf Ekle'),
            ),
          ],
        );
      },
    );
  }

  void _openPhotoPreviewDialog(String url) {
    showDialog<void>(
      context: context,
      builder: (dialogContext) {
        return Dialog(
          child: InteractiveViewer(
            child: Image.network(
              url,
              fit: BoxFit.contain,
              errorBuilder: (_, error, stackTrace) {
                debugPrint('[Photo] preview load error url=$url error=$error');
                return const Icon(
                  Icons.broken_image_outlined,
                  size: 120,
                );
              },
            ),
          ),
        );
      },
    );
  }

  void _openCompletedOperationPhotoDialog({
    required String operationId,
    required String operationName,
  }) {
    showDialog<void>(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          title: Text(operationName.isNotEmpty ? operationName : 'İşlem Fotoğrafları'),
          content: SizedBox(
            width: 520,
            height: 360,
            child: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
              stream: _completedOperationPhotoCollection(operationId)
                  .orderBy('createdAt', descending: true)
                  .snapshots(),
              builder: (context, snapshot) {
                if (snapshot.hasError) {
                  return const Text('Fotoğraflar yüklenemedi.');
                }
                if (!snapshot.hasData) {
                  return const Center(child: CircularProgressIndicator());
                }
                final docs = snapshot.data!.docs;
                if (docs.isEmpty) {
                  return const Text('Henüz fotoğraf bulunmuyor.');
                }
                return GridView.builder(
                  shrinkWrap: true,
                  itemCount: docs.length,
                  gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: 3,
                    mainAxisSpacing: 8,
                    crossAxisSpacing: 8,
                  ),
                  itemBuilder: (context, index) {
                    final doc = docs[index];
                    final data = doc.data();
                    final url = (data['url'] ?? '').toString().trim();
                    final storagePath = (data['storagePath'] ?? '').toString().trim();
                    debugPrint(
                      '[Photo] operation photo doc id=${doc.id} url=$url storagePath=$storagePath',
                    );
                    if (url.isEmpty) {
                      return const SizedBox.shrink();
                    }
                    return ClipRRect(
                      borderRadius: BorderRadius.circular(10),
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          Material(
                            color: Colors.transparent,
                            child: InkWell(
                              onTap: () => _openPhotoPreviewDialog(url),
                              child: FutureBuilder<_ResolvedStorageImage?>(
                                future: _resolveStorageImage(
                                  storagePath: storagePath,
                                  fallbackUrl: url,
                                ),
                                builder: (context, snapshot) {
                                  if (snapshot.connectionState ==
                                      ConnectionState.waiting) {
                                    return const Center(
                                      child: CircularProgressIndicator(),
                                    );
                                  }
                                  final resolved = snapshot.data;
                                  if (resolved == null ||
                                      ((resolved.bytes == null ||
                                              resolved.bytes!.isEmpty) &&
                                          (resolved.url == null ||
                                              resolved.url!.trim().isEmpty))) {
                                    return const Center(
                                      child: Icon(Icons.broken_image_outlined),
                                    );
                                  }
                                  if (resolved.bytes != null &&
                                      resolved.bytes!.isNotEmpty) {
                                    return Image.memory(
                                      resolved.bytes!,
                                      fit: BoxFit.cover,
                                    );
                                  }
                                  final resolvedUrl = resolved.url!.trim();
                                  return Image.network(
                                    resolvedUrl,
                                    fit: BoxFit.cover,
                                    errorBuilder: (_, error, stackTrace) {
                                      debugPrint(
                                        '[Photo] grid load error url=$resolvedUrl error=$error',
                                      );
                                      return const Center(
                                        child: Icon(Icons.broken_image_outlined),
                                      );
                                    },
                                  );
                                },
                              ),
                            ),
                          ),
                          if (_isManager)
                            Positioned(
                              top: 4,
                              right: 4,
                              child: DecoratedBox(
                                decoration: BoxDecoration(
                                  color: Colors.black.withOpacity(0.55),
                                  shape: BoxShape.circle,
                                ),
                                child: IconButton(
                                  icon: const Icon(
                                    Icons.delete_outline,
                                    color: Colors.white,
                                    size: 18,
                                  ),
                                  padding: EdgeInsets.zero,
                                  constraints: const BoxConstraints(
                                    minWidth: 28,
                                    minHeight: 28,
                                  ),
                                  onPressed: () => _confirmDeleteCompletedOperationPhoto(
                                    operationId: operationId,
                                    photoId: doc.id,
                                    storagePath: storagePath,
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    );
                  },
                );
              },
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: const Text('Kapat'),
            ),
            FilledButton.icon(
              onPressed: () => _showCompletedOperationPhotoSourceSheet(
                operationId: operationId,
                operationName: operationName,
              ),
              icon: const Icon(Icons.add_a_photo_outlined),
              label: const Text('Fotoğraf Ekle'),
            ),
          ],
        );
      },
    );
  }

  Future<void> _confirmDeleteCompletedOperationPhoto({
    required String operationId,
    required String photoId,
    required String storagePath,
  }) async {
    if (!_isManager) {
      return;
    }
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          title: const Text('Fotoğrafı Sil'),
          content: const Text('Bu fotoğrafı silmek istiyor musunuz?'),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('Vazgeç'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: const Text('Sil'),
            ),
          ],
        );
      },
    );
    if (confirmed != true) {
      return;
    }
    await _deleteCompletedOperationPhoto(
      operationId: operationId,
      photoId: photoId,
      storagePath: storagePath,
    );
  }

  Future<void> _deleteCompletedOperationPhoto({
    required String operationId,
    required String photoId,
    required String storagePath,
  }) async {
    if (!_isManager) {
      return;
    }
    try {
      if (storagePath.isNotEmpty) {
        await FirebaseStorage.instance.ref(storagePath).delete();
      }
    } catch (_) {
      // Storage entry might already be removed.
    }
    try {
      await _completedOperationPhotoCollection(operationId).doc(photoId).delete();
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Fotoğraf silinemedi: $error')),
        );
      }
    }
  }

  Future<void> _showCompletedOperationPhotoSourceSheet({
    required String operationId,
    required String operationName,
  }) async {
    final result = await showModalBottomSheet<ImageSource>(
      context: context,
      builder: (sheetContext) {
        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                leading: const Icon(Icons.photo_camera_outlined),
                title: const Text('Kamera'),
                onTap: () => Navigator.of(sheetContext).pop(ImageSource.camera),
              ),
              ListTile(
                leading: const Icon(Icons.photo_library_outlined),
                title: const Text('Galeri'),
                onTap: () => Navigator.of(sheetContext).pop(ImageSource.gallery),
              ),
            ],
          ),
        );
      },
    );
    if (result == null || !mounted) {
      return;
    }
    await _handleCompletedOperationPhotoPick(
      operationId: operationId,
      operationName: operationName,
      source: result,
    );
  }

  Future<void> _handleCompletedOperationPhotoPick({
    required String operationId,
    required String operationName,
    required ImageSource source,
  }) async {
    if (widget.id.trim().isEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Danışan kimliği bulunamadı.')),
        );
      }
      return;
    }
    final kurumkodu = (kurum.data['kurumkodu'] ?? '').toString();
    if (kurumkodu.isEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Kurum bilgisi bulunamadı.')),
        );
      }
      return;
    }

    final picker = ImagePicker();
    final picked = await picker.pickImage(source: source);
    if (picked == null) {
      return;
    }

    final rawBytes = await picked.readAsBytes();
    final optimized = optimizeImageBytes(rawBytes, maxDimension: 1080, quality: 72);
    final photoId = FirebaseFirestore.instance.collection('_').doc().id;
    final storageRef = PhotoStorageService.studentOperationPhotoRef(
      kurumkodu,
      widget.id,
      operationId,
      photoId,
    );
    final storagePath = storageRef.fullPath;

    try {
      debugPrint('[Photo] upload operation start path=$storagePath');
      await storageRef.putData(
        optimized,
        SettableMetadata(contentType: 'image/jpeg'),
      );
      final downloadUrl = await storageRef.getDownloadURL();
      debugPrint('[Photo] upload operation done url=$downloadUrl');
      await _completedOperationPhotoCollection(operationId).doc(photoId).set({
        'url': downloadUrl,
        'storagePath': storagePath,
        'operationId': operationId,
        'operationName': operationName,
        'createdAt': FieldValue.serverTimestamp(),
        'createdById': _currentUserId(),
        'createdByName': _resolveUserDisplayName(user.data),
      });
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              source == ImageSource.camera
                  ? 'Fotoğraf kaydedildi.'
                  : 'Fotoğraf eklendi.',
            ),
          ),
        );
      }
    } on FirebaseException catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Fotoğraf eklenemedi: ${error.message}')),
        );
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Fotoğraf eklenemedi: $error')),
        );
      }
    }
  }

  CollectionReference<Map<String, dynamic>> _completedOperationPhotoCollection(
    String operationId,
  ) {
    return _danisanDoc.collection('islemler').doc(operationId).collection('fotograflar');
  }

  Future<void> _showOperationPhotoSourceSheet(
    _ReservationEntry entry,
    _ReservationOperationData operation,
  ) async {
    if (!_canUpdateReservation) {
      return;
    }
    final result = await showModalBottomSheet<ImageSource>(
      context: context,
      builder: (sheetContext) {
        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                leading: const Icon(Icons.photo_camera_outlined),
                title: const Text('Kamera'),
                onTap: () => Navigator.of(sheetContext).pop(ImageSource.camera),
              ),
              ListTile(
                leading: const Icon(Icons.photo_library_outlined),
                title: const Text('Galeri'),
                onTap: () => Navigator.of(sheetContext).pop(ImageSource.gallery),
              ),
            ],
          ),
        );
      },
    );
    if (result == null || !mounted) {
      return;
    }
    await _handleOperationPhotoPick(entry, operation, result);
  }

  Future<void> _handleOperationPhotoPick(
    _ReservationEntry entry,
    _ReservationOperationData operation,
    ImageSource source,
  ) async {
    if (widget.id.trim().isEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Danışan kimliği bulunamadı.')),
        );
      }
      return;
    }
    final kurumkodu = (kurum.data['kurumkodu'] ?? '').toString();
    if (kurumkodu.isEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Kurum bilgisi bulunamadı.')),
        );
      }
      return;
    }

    final picker = ImagePicker();
    final picked = await picker.pickImage(source: source);
    if (picked == null) {
      return;
    }

    final rawBytes = await picked.readAsBytes();
    final optimized = optimizeImageBytes(rawBytes, maxDimension: 1080, quality: 72);
    final operationKey = _buildOperationPhotoKey(operation);
    final operationId = (operation.operationId ?? '').trim();
    final operationPathId = operationId.isNotEmpty ? operationId : operationKey;
    final photoId = FirebaseFirestore.instance.collection('_').doc().id;
    final storageRef = PhotoStorageService.reservationOperationPhotoRef(
      kurumkodu,
      widget.id,
      operationPathId,
      photoId,
    );
    final storagePath = storageRef.fullPath;

    try {
      debugPrint('[Photo] upload reservation operation start path=$storagePath');
      await storageRef.putData(
        optimized,
        SettableMetadata(contentType: 'image/jpeg'),
      );
      final downloadUrl = await storageRef.getDownloadURL();
      debugPrint('[Photo] upload reservation operation done url=$downloadUrl');
      await _operationPhotoCollection(operationPathId).doc(photoId).set({
        'url': downloadUrl,
        'storagePath': storagePath,
        'operationKey': operationKey,
        'operationId': operationId,
        'operationName': operation.operationName ?? '',
        'reservationId': entry.id,
        'createdAt': FieldValue.serverTimestamp(),
        'createdById': _currentUserId(),
        'createdByName': _resolveUserDisplayName(user.data),
      });
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              source == ImageSource.camera
                  ? 'Fotoğraf kaydedildi.'
                  : 'Fotoğraf eklendi.',
            ),
          ),
        );
      }
    } on FirebaseException catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Fotoğraf eklenemedi: ${error.message}')),
        );
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Fotoğraf eklenemedi: $error')),
        );
      }
    }
  }

  CollectionReference<Map<String, dynamic>> _operationPhotoCollection(
    String operationId,
  ) {
    return _danisanDoc
        .collection('islemFotograflari')
        .doc(operationId)
        .collection('fotograflar');
  }

  String _buildOperationPhotoKey(_ReservationOperationData operation) {
    final rawKey = (operation.operationId ?? '').trim().isNotEmpty
        ? operation.operationId!.trim()
        : (operation.operationName ?? 'islem').trim();
    return rawKey.replaceAll(RegExp(r'[^a-zA-Z0-9_-]+'), '_');
  }

  Future<void> _showReservationForm(
    _ReservationSelection selection,
    Map<String, dynamic> data, {
    List<_OperationOption>? allowedOperations,
    _StudentPackageItem? package,
  }) async {
    final kurumkodu = (kurum.data['kurumkodu'] ?? '').toString();
    if (kurumkodu.isEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Kurum bilgisi bulunamadı.')),
        );
      }
      return;
    }
    _logReservation('open create form', {
      'day': selection.day.toIso8601String(),
      'startMinutes': selection.startMinutes,
      'endMinutes': selection.endMinutes,
      'locationId': selection.location.id,
    });

    final allOperations = allowedOperations ?? await _fetchOperationOptions(kurumkodu);
    final operations = allOperations.where((op) {
      if (op.mekanIds.isEmpty) return true;
      return op.mekanIds.contains(selection.location.id);
    }).toList();
    final users = await _fetchUserOptions(kurumkodu);
    final isPackageReservation = package != null;
    final smsProviderId = (kurum.data['smsProviderId'] ?? '').toString().trim();
    final canSendReservationInfo = smsProviderId.isNotEmpty &&
        await _hasValidSmsProvider(smsProviderId);

    if (!mounted) {
      return;
    }
    if (operations.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('İşlem bulunamadı. Önce işlem ekleyin.')),
      );
      return;
    }

    final operationEntries = <_ReservationOperationDraft>[
      _ReservationOperationDraft(),
    ];
    final removedEntries = <_ReservationOperationDraft>[];
    var isSaving = false;
    var sendReservationInfo = canSendReservationInfo;

    Future<void> applyDefaultUser(
      _OperationOption? operation,
      _ReservationOperationDraft entry,
      void Function(void Function()) setState,
    ) async {
      if (operation == null) {
        setState(() {
          entry.assignedUser = null;
        });
        return;
      }
      _UserOption? matchedUser;
      for (final user in users) {
        if (operation.defaultUserId != null && operation.defaultUserId!.isNotEmpty) {
          if (user.id == operation.defaultUserId) {
            matchedUser = user;
            break;
          }
        } else if (operation.defaultUserName != null &&
            operation.defaultUserName!.isNotEmpty) {
          if (user.shortLabel == operation.defaultUserName ||
              user.displayName == operation.defaultUserName) {
            matchedUser = user;
            break;
          }
        }
      }
      setState(() {
        entry.assignedUser = matchedUser;
        if (!isPackageReservation &&
            operation.price > 0 &&
            (entry.priceController.text.trim().isEmpty || !_canUpdatePrice)) {
          entry.priceController.text = _formatPrice(operation.price);
        }
        if (isPackageReservation) {
          entry.priceController.text = _formatPrice(0);
        }
      });
    }

    final result = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        return StatefulBuilder(
          builder: (context, setState) {
            final dateLabel = DateFormat('dd.MM.yyyy').format(selection.day);
            final timeLabel =
                '${_formatMinutes(selection.startMinutes)} - ${_formatMinutes(selection.endMinutes)}';
            return AlertDialog(
              title: const Text('Rezervasyon Kartı'),
              content: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Tarih: $dateLabel',
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                    const SizedBox(height: 4),
                    Text('Saat: $timeLabel'),
                    const SizedBox(height: 4),
                    Text('Mekan: ${selection.location.name}'),
                    const SizedBox(height: 16),
                    ...operationEntries.asMap().entries.map((entry) {
                      final index = entry.key;
                      final item = entry.value;
                      return Padding(
                        padding: const EdgeInsets.only(bottom: 12),
                        child: Container(
                          key: item.key,
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(12),
                            color: Theme.of(context).colorScheme.surfaceVariant.withOpacity(0.4),
                          ),
                          child: Column(
                            children: [
                              Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      'İşlem ${index + 1}',
                                      style: const TextStyle(fontWeight: FontWeight.w600),
                                    ),
                                  ),
                                  if (operationEntries.length > 1)
                                    IconButton(
                                      tooltip: 'İşlemi kaldır',
                                      icon: const Icon(Icons.delete_outline),
                                      onPressed: isSaving
                                          ? null
                                          : () {
                                              setState(() {
                                        final removed = operationEntries.removeAt(index);
                                        removedEntries.add(removed);
                                              });
                                            },
                                    ),
                                ],
                              ),
                              const SizedBox(height: 8),
                              DropdownButtonFormField<_OperationOption>(
                                value: item.operation,
                                items: operations
                                    .map(
                                      (operation) => DropdownMenuItem(
                                        value: operation,
                                        enabled: !isPackageReservation ||
                                            _isPackageOperationAvailable(operation),
                                        child: Text(_buildOperationSelectionLabel(operation)),
                                      ),
                                    )
                                    .toList(),
                                onChanged: isSaving
                                    ? null
                                    : (value) async {
                                        setState(() {
                                          item.operation = value;
                                        });
                                        await applyDefaultUser(value, item, setState);
                                      },
                                decoration: const InputDecoration(
                                  labelText: 'İşlem',
                                  border: OutlineInputBorder(),
                                ),
                                isExpanded: true,
                              ),
                              const SizedBox(height: 12),
                              TextFormField(
                                controller: item.priceController,
                                enabled: !isPackageReservation && _canUpdatePrice && !isSaving,
                                keyboardType:
                                    const TextInputType.numberWithOptions(decimal: true),
                                decoration: const InputDecoration(
                                  labelText: 'İşlem Ücreti (TL)',
                                  border: OutlineInputBorder(),
                                ),
                              ),
                              const SizedBox(height: 12),
                              DropdownButtonFormField<_UserOption?>(
                                value: item.assignedUser,
                                items: [
                                  const DropdownMenuItem<_UserOption?>(
                                    value: null,
                                    child: Text('Çalışan atanmasın'),
                                  ),
                                  ...users.map(
                                    (user) => DropdownMenuItem<_UserOption?>(
                                      value: user,
                                      child: Text(user.displayName),
                                    ),
                                  ),
                                ],
                                onChanged: isSaving
                                    ? null
                                    : (value) {
                                        setState(() {
                                          item.assignedUser = value;
                                        });
                                      },
                                decoration: const InputDecoration(
                                  labelText: 'Çalışan (opsiyonel)',
                                  border: OutlineInputBorder(),
                                ),
                                isExpanded: true,
                              ),
                              const SizedBox(height: 12),
                              TextFormField(
                                controller: item.noteController,
                                decoration: const InputDecoration(
                                  labelText: 'Açıklama (opsiyonel)',
                                  border: OutlineInputBorder(),
                                ),
                                minLines: 2,
                                maxLines: 3,
                              ),
                            ],
                          ),
                        ),
                      );
                    }),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: TextButton.icon(
                        onPressed: isSaving
                            ? null
                            : () {
                                setState(() {
                                  operationEntries.add(_ReservationOperationDraft());
                                });
                              },
                        icon: const Icon(Icons.add),
                        label: const Text('İşlem Ekle'),
                      ),
                    ),
                    CheckboxListTile(
                      contentPadding: EdgeInsets.zero,
                      value: canSendReservationInfo && sendReservationInfo,
                      onChanged: (isSaving || !canSendReservationInfo)
                          ? null
                          : (value) {
                              setState(() {
                                sendReservationInfo = value ?? true;
                              });
                            },
                      title: const Text('Rezervasyon bilgisi gönder'),
                      subtitle: canSendReservationInfo
                          ? null
                          : const Text('SMS sağlayıcısı tanımlı değil'),
                      controlAffinity: ListTileControlAffinity.leading,
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: isSaving ? null : () => Navigator.of(dialogContext).pop(),
                  child: const Text('Vazgeç'),
                ),
                FilledButton(
                  onPressed: isSaving
                      ? null
                      : () async {
                          _logReservation('create save tapped', {
                            'operationsCount': operationEntries.length,
                          });
                          final operationsToSave = <_ReservationOperationData>[];
                          for (var index = 0; index < operationEntries.length; index += 1) {
                            final entry = operationEntries[index];
                            if (entry.operation == null) {
                              _logReservation('create validation failed: operation missing', {
                                'index': index,
                              });
                              ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(content: Text('Lütfen işlem seçin.')),
                              );
                              return;
                            }
                            if (isPackageReservation &&
                                !_isPackageOperationAvailable(entry.operation!)) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(content: Text('Seans hakkı tükenmiş.')),
                              );
                              return;
                            }
                            final rawPrice = entry.priceController.text.trim();
                            final price = isPackageReservation
                                ? 0.0
                                : _tryParsePrice(rawPrice, emptyAsZero: true);
                            if (!isPackageReservation &&
                                (price == null || price < 0)) {
                              _logReservation('create validation failed: invalid price', {
                                'index': index,
                                'rawPrice': rawPrice,
                              });
                              ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(
                                  content:
                                      Text('Ücret boş, 0 veya pozitif bir değer olmalı.'),
                                ),
                              );
                              return;
                            }
                            operationsToSave.add(
                              _ReservationOperationData(
                                operationId: entry.operation!.id,
                                operationName: entry.operation!.name,
                                operationCategoryId: entry.operation!.categoryId,
                                operationCategoryName: entry.operation!.categoryName,
                                operationPrice: price,
                                assignedUserId: entry.assignedUser?.id,
                                assignedUserName: entry.assignedUser?.shortLabel,
                                note: entry.noteController.text.trim(),
                                packageInstanceId: entry.operation!.packageInstanceId,
                                packageCode: entry.operation!.packageCode,
                                packageName: entry.operation!.packageName,
                                malzemeKullan: entry.operation!.malzemeKullan,
                                malzemeler: entry.operation!.malzemeler,
                              ),
                            );
                          }
                          setState(() {
                            isSaving = true;
                          });
                          _logReservation('create saving', {
                            'operationsCount': operationsToSave.length,
                          });
                          final saved = await _saveReservation(
                            selection: selection,
                            studentData: data,
                            operations: operationsToSave,
                            sendReservationInfo: sendReservationInfo,
                          );
                          if (!mounted || !dialogContext.mounted) {
                            return;
                          }
                          setState(() {
                            isSaving = false;
                          });
                          _logReservation('create save result', {'saved': saved});
                          if (saved) {
                            Navigator.of(dialogContext).pop(true);
                          }
                        },
                  child: isSaving
                      ? const SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Text('Kaydet'),
                ),
              ],
            );
          },
        );
      },
    );

    await _disposeReservationDrafts(operationEntries, removedEntries);

    if (result == true) {
      return;
    }
  }

  Future<void> _confirmDeleteReservation(_ReservationEntry entry) async {
    if (!_canUpdateReservation) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Bu işlem için yetkiniz yok.')),
        );
      }
      return;
    }
    final confirm = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Rezervasyon Silinsin mi?'),
        content: const Text('Bu rezervasyonu silmek istediğinize emin misiniz?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Vazgeç'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Sil'),
          ),
        ],
      ),
    );

    if (confirm != true) {
      return;
    }

    try {
      await AdminReservationService().save(orgId: (kurum.data['kurumkodu'] ?? '').toString(), customerId: widget.id, reservationId: entry.id, update: true, payload: {}, action: 'remove');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Rezervasyon silindi.')),
        );
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Rezervasyon silinemedi: $error')),
        );
      }
    }
  }

  Future<void> _openReservationUpdateForm(_ReservationEntry entry) async {
    if (!_canUpdateReservation) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Bu işlem için yetkiniz yok.')),
        );
      }
      return;
    }
    if (entry.operations.any((op) => op.packageInstanceId?.isNotEmpty == true)) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Paketli rezervasyonlar düzenlenemez.')),
        );
      }
      return;
    }
    final kurumkodu = (kurum.data['kurumkodu'] ?? '').toString();
    if (kurumkodu.isEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Kurum bilgisi bulunamadı.')),
        );
      }
      return;
    }

    final locations = await _fetchMekanOptions(kurumkodu);
    final operations = await _fetchOperationOptions(kurumkodu);
    final users = await _fetchUserOptions(kurumkodu);

    if (!mounted) {
      return;
    }
    if (locations.isEmpty || operations.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Rezervasyon bilgileri yüklenemedi.')),
      );
      return;
    }

    _MekanOption? selectedLocation;
    if (entry.locationId?.isNotEmpty == true) {
      for (final location in locations) {
        if (location.id == entry.locationId) {
          selectedLocation = location;
          break;
        }
      }
    }
    selectedLocation ??= locations.firstWhere(
      (location) => location.name == entry.locationName,
      orElse: () => locations.first,
    );

    final operationOptions = [...operations];
    final initialOperations = entry.operations.isNotEmpty
        ? entry.operations
        : (entry.operationName?.isNotEmpty == true
            ? [
                _ReservationOperationData(
                  operationId: entry.operationId,
                  operationName: entry.operationName,
                  operationCategoryId: entry.operationCategoryId,
                  operationCategoryName: entry.operationCategoryName,
                  operationPrice: entry.operationPrice,
                  assignedUserId: entry.assignedUserId,
                  assignedUserName: entry.assignedUserName,
                  note: null,
                  packageInstanceId: null,
                  packageCode: null,
                  packageName: null,
                ),
              ]
            : <_ReservationOperationData>[]);

    _OperationOption? resolveOperationOption(
      _ReservationOperationData data,
      int index,
    ) {
      if (data.operationId != null && data.operationId!.isNotEmpty) {
        for (final option in operationOptions) {
          if (option.id == data.operationId) {
            return option;
          }
        }
      }
      if (data.operationName != null && data.operationName!.isNotEmpty) {
        final fallback = _OperationOption(
          id: data.operationId?.isNotEmpty == true
              ? data.operationId!
              : 'custom-$index',
          name: data.operationName!,
          categoryId: data.operationCategoryId ?? '',
          categoryName: data.operationCategoryName ?? '',
          price: data.operationPrice ?? 0,
        );
        operationOptions.add(fallback);
        return fallback;
      }
      return null;
    }

    _UserOption? resolveUserOption(_ReservationOperationData data) {
      if (data.assignedUserId != null && data.assignedUserId!.isNotEmpty) {
        for (final user in users) {
          if (user.id == data.assignedUserId) {
            return user;
          }
        }
      }
      if (data.assignedUserName != null && data.assignedUserName!.isNotEmpty) {
        for (final user in users) {
          if (user.shortLabel == data.assignedUserName ||
              user.displayName == data.assignedUserName) {
            return user;
          }
        }
      }
      return null;
    }

    final operationEntries = <_ReservationOperationDraft>[];
    final removedEntries = <_ReservationOperationDraft>[];
    for (var index = 0; index < initialOperations.length; index += 1) {
      final data = initialOperations[index];
      final resolvedOperation = resolveOperationOption(data, index);
      final resolvedUser = resolveUserOption(data);
      operationEntries.add(
        _ReservationOperationDraft(
          operation: resolvedOperation,
          assignedUser: resolvedUser,
          priceController: TextEditingController(
            text: data.operationPrice != null
                ? _formatPrice(data.operationPrice!)
                : (resolvedOperation != null && resolvedOperation.price > 0
                    ? _formatPrice(resolvedOperation.price)
                    : ''),
          ),
          noteController: TextEditingController(text: data.note ?? ''),
        ),
      );
    }
    if (operationEntries.isEmpty) {
      operationEntries.add(_ReservationOperationDraft());
    }

    var selectedDate = DateUtils.dateOnly(entry.date ?? DateTime.now());
    var startMinutes = entry.startMinutes ?? 9 * 60;
    var endMinutes = entry.endMinutes ?? startMinutes + _slotDurationMinutes;
    var startTime = TimeOfDay(
      hour: startMinutes ~/ 60,
      minute: startMinutes % 60,
    );
    var endTime = TimeOfDay(
      hour: endMinutes ~/ 60,
      minute: endMinutes % 60,
    );
    var isSaving = false;

    Future<void> applyDefaultUser(
      _OperationOption? operation,
      _ReservationOperationDraft entry,
      void Function(void Function()) setState,
    ) async {
      if (operation == null) {
        setState(() {
          entry.assignedUser = null;
        });
        return;
      }
      _UserOption? matchedUser;
      for (final user in users) {
        if (operation.defaultUserId != null && operation.defaultUserId!.isNotEmpty) {
          if (user.id == operation.defaultUserId) {
            matchedUser = user;
            break;
          }
        } else if (operation.defaultUserName != null &&
            operation.defaultUserName!.isNotEmpty) {
          if (user.shortLabel == operation.defaultUserName ||
              user.displayName == operation.defaultUserName) {
            matchedUser = user;
            break;
          }
        }
      }
      setState(() {
        entry.assignedUser = matchedUser;
        if (operation.price > 0 &&
            (entry.priceController.text.trim().isEmpty || !_canUpdatePrice)) {
          entry.priceController.text = _formatPrice(operation.price);
        }
      });
    }

    final result = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        return StatefulBuilder(
          builder: (context, setState) {
            return AlertDialog(
              title: const Text('Rezervasyonu Güncelle'),
              content: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      children: [
                        const Icon(Icons.event_outlined),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            DateFormat('dd.MM.yyyy').format(selectedDate),
                          ),
                        ),
                        TextButton(
                          onPressed: isSaving
                              ? null
                              : () async {
                                  final picked = await showDatePicker(
                                    context: context,
                                    initialDate: selectedDate,
                                    firstDate: DateTime(2000),
                                    lastDate: DateTime(2100),
                                  );
                                  if (picked != null) {
                                    setState(() {
                                      selectedDate = DateUtils.dateOnly(picked);
                                    });
                                  }
                                },
                          child: const Text('Tarih seç'),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        const Icon(Icons.schedule),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            'Başlangıç: ${_formatTimeLabel(startTime)}',
                          ),
                        ),
                        TextButton(
                          onPressed: isSaving
                              ? null
                              : () async {
                                  final picked = await showTimePicker(
                                    context: context,
                                    initialTime: startTime,
                                  );
                                  if (picked != null) {
                                    setState(() {
                                      startTime = picked;
                                    });
                                  }
                                },
                          child: const Text('Saat seç'),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Row(
                      children: [
                        const Icon(Icons.timelapse_outlined),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            'Bitiş: ${_formatTimeLabel(endTime)}',
                          ),
                        ),
                        TextButton(
                          onPressed: isSaving
                              ? null
                              : () async {
                                  final picked = await showTimePicker(
                                    context: context,
                                    initialTime: endTime,
                                  );
                                  if (picked != null) {
                                    setState(() {
                                      endTime = picked;
                                    });
                                  }
                                },
                          child: const Text('Saat seç'),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    DropdownButtonFormField<_MekanOption>(
                      value: selectedLocation,
                      items: locations
                          .map(
                            (location) => DropdownMenuItem(
                              value: location,
                              child: Text(location.name),
                            ),
                          )
                          .toList(),
                      onChanged: isSaving
                          ? null
                          : (value) {
                              setState(() {
                                selectedLocation = value;
                              });
                            },
                      decoration: const InputDecoration(
                        labelText: 'Mekan',
                        border: OutlineInputBorder(),
                      ),
                      isExpanded: true,
                    ),
                    const SizedBox(height: 12),
                    ...operationEntries.asMap().entries.map((entry) {
                      final index = entry.key;
                      final item = entry.value;
                      return Padding(
                        padding: const EdgeInsets.only(bottom: 12),
                        child: Container(
                          key: item.key,
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(12),
                            color: Theme.of(context).colorScheme.surfaceVariant.withOpacity(0.4),
                          ),
                          child: Column(
                            children: [
                              Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      'İşlem ${index + 1}',
                                      style: const TextStyle(fontWeight: FontWeight.w600),
                                    ),
                                  ),
                                  if (operationEntries.length > 1)
                                    IconButton(
                                      tooltip: 'İşlemi kaldır',
                                      icon: const Icon(Icons.delete_outline),
                                      onPressed: isSaving
                                          ? null
                                          : () {
                                              setState(() {
                                                final removed = operationEntries.removeAt(index);
                                                removedEntries.add(removed);
                                              });
                                            },
                                    ),
                                ],
                              ),
                              const SizedBox(height: 8),
                              DropdownButtonFormField<_OperationOption>(
                                value: item.operation,
                                items: operationOptions
                                    .map(
                                      (operation) => DropdownMenuItem(
                                        value: operation,
                                        child: Text(operation.label),
                                      ),
                                    )
                                    .toList(),
                                onChanged: isSaving
                                    ? null
                                    : (value) async {
                                        setState(() {
                                          item.operation = value;
                                        });
                                        await applyDefaultUser(value, item, setState);
                                      },
                                decoration: const InputDecoration(
                                  labelText: 'İşlem',
                                  border: OutlineInputBorder(),
                                ),
                                isExpanded: true,
                              ),
                              const SizedBox(height: 12),
                              TextFormField(
                                controller: item.priceController,
                                enabled: _canUpdatePrice && !isSaving,
                                keyboardType:
                                    const TextInputType.numberWithOptions(decimal: true),
                                decoration: const InputDecoration(
                                  labelText: 'İşlem Ücreti (TL)',
                                  border: OutlineInputBorder(),
                                ),
                              ),
                              const SizedBox(height: 12),
                              DropdownButtonFormField<_UserOption?>(
                                value: item.assignedUser,
                                items: [
                                  const DropdownMenuItem<_UserOption?>(
                                    value: null,
                                    child: Text('Çalışan atanmasın'),
                                  ),
                                  ...users.map(
                                    (user) => DropdownMenuItem<_UserOption?>(
                                      value: user,
                                      child: Text(user.displayName),
                                    ),
                                  ),
                                ],
                                onChanged: isSaving
                                    ? null
                                    : (value) {
                                        setState(() {
                                          item.assignedUser = value;
                                        });
                                      },
                                decoration: const InputDecoration(
                                  labelText: 'Çalışan (opsiyonel)',
                                  border: OutlineInputBorder(),
                                ),
                                isExpanded: true,
                              ),
                              const SizedBox(height: 12),
                              TextFormField(
                                controller: item.noteController,
                                decoration: const InputDecoration(
                                  labelText: 'Açıklama (opsiyonel)',
                                  border: OutlineInputBorder(),
                                ),
                                minLines: 2,
                                maxLines: 3,
                              ),
                            ],
                          ),
                        ),
                      );
                    }),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: TextButton.icon(
                        onPressed: isSaving
                            ? null
                            : () {
                                setState(() {
                                  operationEntries.add(_ReservationOperationDraft());
                                });
                              },
                        icon: const Icon(Icons.add),
                        label: const Text('İşlem Ekle'),
                      ),
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: isSaving ? null : () => Navigator.of(dialogContext).pop(),
                  child: const Text('Vazgeç'),
                ),
                FilledButton(
                  onPressed: isSaving
                      ? null
                      : () async {
                          if (selectedLocation == null) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(
                                content: Text('Lütfen tüm alanları doldurun.'),
                              ),
                            );
                            return;
                          }
                          final startValue = startTime.hour * 60 + startTime.minute;
                          final endValue = endTime.hour * 60 + endTime.minute;
                          if (endValue <= startValue) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(
                                content: Text('Bitiş saati başlangıçtan sonra olmalı.'),
                              ),
                            );
                            return;
                          }
                          final operationsToSave = <_ReservationOperationData>[];
                          for (final entry in operationEntries) {
                            if (entry.operation == null) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(content: Text('Lütfen işlem seçin.')),
                              );
                              return;
                            }
                            final rawPrice = entry.priceController.text.trim();
                            final opPrice = _tryParsePrice(rawPrice, emptyAsZero: true);
                            if (opPrice == null || opPrice < 0) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(
                                  content:
                                      Text('Ücret boş, 0 veya pozitif bir değer olmalı.'),
                                ),
                              );
                              return;
                            }
                            operationsToSave.add(
                              _ReservationOperationData(
                                operationId: entry.operation!.id,
                                operationName: entry.operation!.name,
                                operationCategoryId: entry.operation!.categoryId,
                                operationCategoryName: entry.operation!.categoryName,
                                operationPrice: opPrice,
                                assignedUserId: entry.assignedUser?.id,
                                assignedUserName: entry.assignedUser?.shortLabel,
                                note: entry.noteController.text.trim(),
                                packageInstanceId: null,
                                packageCode: null,
                                packageName: null,
                                malzemeKullan: entry.operation!.malzemeKullan,
                                malzemeler: entry.operation!.malzemeler,
                              ),
                            );
                          }
                          setState(() {
                            isSaving = true;
                          });
                          final saved = await _updateReservation(
                            entry: entry,
                            date: selectedDate,
                            startMinutes: startValue,
                            endMinutes: endValue,
                            location: selectedLocation!,
                            operations: operationsToSave,
                          );
                          if (!mounted || !dialogContext.mounted) {
                            return;
                          }
                          setState(() {
                            isSaving = false;
                          });
                          if (saved) {
                            Navigator.of(dialogContext).pop(true);
                          }
                        },
                  child: isSaving
                      ? const SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Text('Kaydet'),
                ),
              ],
            );
          },
        );
      },
    );

    await _disposeReservationDrafts(operationEntries, removedEntries);

    if (result == true) {
      return;
    }
  }

  Future<bool> _saveReservation({
    required _ReservationSelection selection,
    required Map<String, dynamic> studentData,
    required List<_ReservationOperationData> operations,
    required bool sendReservationInfo,
  }) async {
    final kurumkodu = (kurum.data['kurumkodu'] ?? '').toString();
    if (kurumkodu.isEmpty) {
      _logReservation('save aborted: empty kurumkodu');
      return false;
    }

    _logReservation('save start', {
      'customerId': widget.id,
      'operationsCount': operations.length,
      'locationId': selection.location.id,
      'startMinutes': selection.startMinutes,
      'endMinutes': selection.endMinutes,
    });

    final name = (studentData['adi'] ?? '').toString().trim();
    final surname = (studentData['soyadi'] ?? '').toString().trim();
    final customerName =
        [name, surname].where((part) => part.isNotEmpty).join(' ').trim();
    final customerShortName = _buildShortName(name, surname);

    final startDateTime =
        _buildDateTimeFromMinutes(selection.day, selection.startMinutes);

    final createdByName = _resolveUserDisplayName(user.data);
    final createdById = (user.data['email'] ?? user.data['uid'] ?? '').toString();

    final primaryOperation = operations.first;
    final assignedUserColor =
        await _resolveUserColorValueFromProfile(primaryOperation.assignedUserId);
    final payload = <String, dynamic>{
      'customerId': widget.id,
      'customerName': customerName,
      'customerShortName': customerShortName,
      'locationId': selection.location.id,
      'locationName': selection.location.name,
      'date': Timestamp.fromDate(startDateTime),
      'startMinutes': selection.startMinutes,
      'endMinutes': selection.endMinutes,
      'operationId': primaryOperation.operationId,
      'operationName': primaryOperation.operationName,
      'operationCategoryId': primaryOperation.operationCategoryId,
      'operationCategoryName': primaryOperation.operationCategoryName,
      'operationPrice': primaryOperation.operationPrice,
      'assignedUserId': primaryOperation.assignedUserId,
      'assignedUserName': primaryOperation.assignedUserName,
      'assignedUserColor': assignedUserColor,
      'operations': operations.map((entry) => entry.toMap()).toList(),
      'createdAt': FieldValue.serverTimestamp(),
      'createdById': createdById,
      'createdByName': createdByName,
    };

    try {
      final docRef = _reservationCollection.doc();
      await AdminReservationService().save(orgId: kurumkodu, customerId: widget.id,
        reservationId: docRef.id, update: false, payload: payload);
      _logReservation('save success', {'docId': docRef.id});

      // Fire-and-forget — bildirim hataları rezervasyon kaydını etkilemez.
      _sendReservationNotifications(
        docId: docRef.id,
        kurumkodu: kurumkodu,
        customerName: customerName,
        startDateTime: startDateTime,
        createdById: _currentUserId(),
        assignedUserId: (primaryOperation.assignedUserId ?? '').trim(),
        assignedUserName: (primaryOperation.assignedUserName ?? '').trim(),
      ).ignore();

      SmsServiceResult? smsResult;
      if (sendReservationInfo) {
        smsResult = await _sendReservationInfoSms(
          selection: selection,
          studentData: studentData,
          operations: operations,
        );
      }
      if (mounted) {
        final message = smsResult == null
            ? 'Rezervasyon kaydedildi.'
            : (smsResult.success
                ? 'Rezervasyon kaydedildi. Bilgilendirme SMSi gönderildi.'
                : 'Rezervasyon kaydedildi ancak SMS gönderilemedi: ${smsResult.message}');
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(message)),
        );
      }
      return true;
    } catch (error, stackTrace) {
      _logReservation('save failed', {
        'error': error.toString(),
        'stack': stackTrace.toString(),
      });
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Rezervasyon kaydedilemedi: $error')),
        );
      }
      return false;
    }
  }

  Future<void> _sendReservationNotifications({
    required String docId,
    required String kurumkodu,
    required String customerName,
    required DateTime startDateTime,
    required String createdById,
    required String assignedUserId,
    required String assignedUserName,
  }) async {
    _logReservation('notification dispatch start', {
      'docId': docId,
      'kurumkodu': kurumkodu,
      'createdById': createdById,
      'assignedUserId': assignedUserId,
      'hasNotificationUrl': const String.fromEnvironment('NOTIFICATION_URL').isNotEmpty,
    });
    final notif = NotificationService(
      notifUrl: const String.fromEnvironment('NOTIFICATION_URL'),
    );
    final dateStr =
        '${startDateTime.day.toString().padLeft(2, '0')}.${startDateTime.month.toString().padLeft(2, '0')}.${startDateTime.year} '
        '${startDateTime.hour.toString().padLeft(2, '0')}:${startDateTime.minute.toString().padLeft(2, '0')}';
    final veri = <String, dynamic>{
      'rezervasyonId': docId,
      'danisanId': widget.id,
      'kurumkodu': kurumkodu,
    };

    final assignedLabel =
        assignedUserName.isNotEmpty ? assignedUserName : assignedUserId;
    try {
      await notif.sendBookingNotifications(
        kurumkodu: kurumkodu,
        reservationTitle: 'Yeni Rezervasyon',
        reservationMessage: '$customerName — $dateStr',
        assignmentTitle: 'Yeni İşlem Ataması',
        assignmentMessage:
            '$customerName için $dateStr tarihli işlem $assignedLabel\'a atandı',
        reservationType: 'rezervasyon',
        assignmentType: 'atama',
        excludeUserId: createdById,
        assignedUserId: assignedUserId,
        veri: veri,
      );
      _logReservation('notification dispatch success', {
        'docId': docId,
      });
    } catch (error, stackTrace) {
      _logReservation('notification dispatch failed', {
        'docId': docId,
        'error': error.toString(),
        'stack': stackTrace.toString(),
      });
      rethrow;
    }
  }

  Future<bool> _savePayment({
    required Map<String, dynamic> data,
    required double amount,
    required _PaymentType type,
    required String note,
  }) async {
    final kurumkodu = (kurum.data['kurumkodu'] ?? '').toString();
    if (kurumkodu.isEmpty) {
      return false;
    }

    final name = (data['adi'] ?? '').toString().trim();
    final surname = (data['soyadi'] ?? '').toString().trim();
    final paidByName = [name, surname].where((part) => part.isNotEmpty).join(' ').trim();
    final receivedByName = _resolveUserDisplayName(user.data).trim();
    final receivedById = _currentUserId();

    final payload = <String, dynamic>{
      'kurumId': (kurum.data['kurumkodu'] ?? '').toString(),
      'amount': amount,
      'type': type.name,
      'note': note,
      'paidById': widget.id,
      'paidByName': paidByName,
      'receivedById': receivedById,
      'receivedByName': receivedByName,
      'createdAt': FieldValue.serverTimestamp(),
    };

    try {
      final paymentRef = _paymentCollection.doc();
      final batch = FirebaseFirestore.instance.batch();
      batch.set(paymentRef, payload);
      batch.update(_danisanDoc, {
        'bakiye': FieldValue.increment(-amount),
      });
      await batch.commit();
      if (mounted && _danisanData != null) {
        setState(() {
          final currentBalance = _parsePriceValue(_danisanData?['bakiye']);
          _danisanData = {
            ...?_danisanData,
            'bakiye': currentBalance - amount,
          };
        });
      }
      return true;
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Ödeme kaydedilemedi: $error')),
        );
      }
      return false;
    }
  }

  Future<bool> _saveManualOperation({
    required _MekanOption location,
    required _OperationOption operation,
    required double price,
    required String assignedUserId,
    required String assignedUserName,
    required String performedById,
    required String performedByName,
    required String note,
    required String entryType,
  }) async {
    final kurumkodu = (kurum.data['kurumkodu'] ?? '').toString();
    if (kurumkodu.isEmpty) {
      return false;
    }

    final operationsRef = _danisanDoc.collection('islemler').doc();
    final payload = <String, dynamic>{
      'locationId': location.id,
      'locationName': location.name,
      'operationId': operation.id,
      'operationName': operation.name,
      'operationCategoryId': operation.categoryId,
      'operationCategoryName': operation.categoryName,
      'operationPrice': price,
      'assignedUserId': assignedUserId,
      'assignedUserName': assignedUserName,
      'performedById': performedById,
      'performedByName': performedByName,
      'note': note,
      'kurumId': (kurum.data['kurumkodu'] ?? '').toString(),
      'entryType': entryType,
      'completedAt': FieldValue.serverTimestamp(),
    };

    try {
      final batch = FirebaseFirestore.instance.batch();
      batch.set(operationsRef, payload);
      batch.update(_danisanDoc, {
        'bakiye': FieldValue.increment(price),
        'sonislemtarihi': FieldValue.serverTimestamp(),
      });
      await batch.commit();
      if (mounted && _danisanData != null) {
        setState(() {
          final currentBalance = _parsePriceValue(_danisanData?['bakiye']);
          _danisanData = {
            ...?_danisanData,
            'bakiye': currentBalance + price,
            'sonislemtarihi': Timestamp.now(),
          };
        });
      }
      // Atanan kullanıcıya bildirim (kendisi kaydediyorsa gerek yok).
      final currentUserId = _currentUserId();
      if (assignedUserId.isNotEmpty && assignedUserId != currentUserId) {
        final studentName = _getStudentDisplayName();
        final notif = NotificationService();
        final allowed = await notif.canReceiveAssignmentNotification(
          userId: assignedUserId,
        );
        if (allowed) {
          notif.sendToUser(
            userId: assignedUserId,
            baslik: 'Yeni İşlem Ataması',
            mesaj: '${operation.name}${studentName.isNotEmpty ? ' — $studentName' : ''}',
            tip: 'atama',
            veri: {'danisanId': widget.id, 'kurumkodu': kurumkodu},
          ).ignore();
        }
      }
      return true;
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('İşlem kaydedilemedi: $error')),
        );
      }
      return false;
    }
  }

  Future<bool> _updateReservation({
    required _ReservationEntry entry,
    required DateTime date,
    required int startMinutes,
    required int endMinutes,
    required _MekanOption location,
    required List<_ReservationOperationData> operations,
  }) async {
    final kurumkodu = (kurum.data['kurumkodu'] ?? '').toString();
    if (kurumkodu.isEmpty) {
      return false;
    }

    final startDateTime = DateTime(
      date.year,
      date.month,
      date.day,
      startMinutes ~/ 60,
      startMinutes % 60,
    );

    final updatedByName = _resolveUserDisplayName(user.data);
    final updatedById = (user.data['email'] ?? user.data['uid'] ?? '').toString();

    final primaryOperation = operations.first;
    final previousAssignedUserId = (entry.assignedUserId ?? '').trim();
    final nextAssignedUserId = (primaryOperation.assignedUserId ?? '').trim();
    final nextAssignedUserName = (primaryOperation.assignedUserName ?? '').trim();
    final assignedUserColor =
        await _resolveUserColorValueFromProfile(primaryOperation.assignedUserId);
    final payload = <String, dynamic>{
      'locationId': location.id,
      'locationName': location.name,
      'date': Timestamp.fromDate(startDateTime),
      'startMinutes': startMinutes,
      'endMinutes': endMinutes,
      'operationId': primaryOperation.operationId,
      'operationName': primaryOperation.operationName,
      'operationCategoryId': primaryOperation.operationCategoryId,
      'operationCategoryName': primaryOperation.operationCategoryName,
      'operationPrice': primaryOperation.operationPrice,
      'assignedUserId': primaryOperation.assignedUserId,
      'assignedUserName': primaryOperation.assignedUserName,
      'assignedUserColor': assignedUserColor,
      'operations': operations.map((op) => op.toMap()).toList(),
      'updatedAt': FieldValue.serverTimestamp(),
      'updatedById': updatedById,
      'updatedByName': updatedByName,
    };

    try {
      await AdminReservationService().save(orgId: kurumkodu, customerId: widget.id,
        reservationId: entry.id, update: true, payload: payload);

      final currentUserId = _currentUserId();
      final assignmentChanged = nextAssignedUserId.isNotEmpty &&
          nextAssignedUserId != previousAssignedUserId;
      final shouldNotifyAssignee =
          assignmentChanged && nextAssignedUserId != currentUserId;
      _logReservation('update reservation assignment check', {
        'reservationId': entry.id,
        'previousAssignedUserId': previousAssignedUserId,
        'nextAssignedUserId': nextAssignedUserId,
        'assignmentChanged': assignmentChanged,
        'shouldNotifyAssignee': shouldNotifyAssignee,
      });

      if (shouldNotifyAssignee) {
        final notif = NotificationService(
          notifUrl: const String.fromEnvironment('NOTIFICATION_URL'),
        );
        final allowed = await notif.canReceiveAssignmentNotification(
          userId: nextAssignedUserId,
        );
        _logReservation('update reservation assignment permission', {
          'reservationId': entry.id,
          'assigneeId': nextAssignedUserId,
          'allowed': allowed,
        });
        if (allowed) {
          final studentName = _getStudentDisplayName();
          final dateStr =
              '${startDateTime.day.toString().padLeft(2, '0')}.${startDateTime.month.toString().padLeft(2, '0')}.${startDateTime.year} '
              '${startDateTime.hour.toString().padLeft(2, '0')}:${startDateTime.minute.toString().padLeft(2, '0')}';
          final assignedLabel =
              nextAssignedUserName.isNotEmpty ? nextAssignedUserName : nextAssignedUserId;
          notif.sendToUser(
            userId: nextAssignedUserId,
            baslik: 'Yeni İşlem Ataması',
            mesaj:
                '${studentName.isNotEmpty ? studentName : 'Danışan'} için $dateStr tarihli işlem $assignedLabel\'a atandı',
            tip: 'atama',
            veri: {
              'rezervasyonId': entry.id,
              'danisanId': widget.id,
              'kurumkodu': kurumkodu,
            },
          ).ignore();
          _logReservation('update reservation assignment notification queued', {
            'reservationId': entry.id,
            'assigneeId': nextAssignedUserId,
          });
        }
      }
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Rezervasyon güncellendi.')),
        );
      }
      return true;
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Rezervasyon güncellenemedi: $error')),
        );
      }
      return false;
    }
  }

  Future<List<_MekanOption>> _fetchMekanOptions(String kurumkodu) async {
    if (kurumkodu.isEmpty) {
      return [];
    }
    final snapshot = await _mekanCollection.get();
    final mekanlar = snapshot.docs
        .map((doc) {
          final data = doc.data();
          final name = (data['adi'] ?? '').toString().trim();
          final sequence = _parseSequenceNo(data['siraNo']);
          return _MekanOption(
            id: doc.id,
            name: name,
            sequence: sequence,
          );
        })
        .where((mekan) => mekan.name.isNotEmpty)
        .toList()
      ..sort((a, b) {
        final firstOrder = a.sequence > 0 ? a.sequence : 1 << 30;
        final secondOrder = b.sequence > 0 ? b.sequence : 1 << 30;
        if (firstOrder != secondOrder) {
          return firstOrder.compareTo(secondOrder);
        }
        return a.name.compareTo(b.name);
      });

    return mekanlar;
  }

  Future<List<_OperationOption>> _fetchOperationOptions(String kurumkodu) async {
    if (kurumkodu.isEmpty) {
      return [];
    }
    final categoriesSnapshot = await _operationCategoryCollection.get();
    final options = <_OperationOption>[];

    for (final categoryDoc in categoriesSnapshot.docs) {
      final categoryData = categoryDoc.data();
      final categoryName = (categoryData['adi'] ?? '').toString().trim();
      final operationsSnapshot =
          await _operationCategoryCollection.doc(categoryDoc.id).collection('islemler').get();

      for (final operationDoc in operationsSnapshot.docs) {
        final data = operationDoc.data();
        final name = (data['adi'] ?? '').toString().trim();
        if (name.isEmpty) {
          continue;
        }
        final price = _parsePriceValue(data['fiyat']);
        final defaultUserId = (data['defaultUserId'] ?? '').toString().trim();
        final defaultUserName =
            (data['defaultUserName'] ?? '').toString().trim();
        final rawMekanIds = data['mekanIds'];
        final mekanIds = rawMekanIds is List
            ? rawMekanIds.whereType<String>().toList()
            : <String>[];
        final malzemeKullan = data['malzemeKullan'] == true;
        final rawMalzemeler = data['malzemeler'];
        final malzemeler = rawMalzemeler is List
            ? rawMalzemeler
                .whereType<Map>()
                .map((e) => Map<String, dynamic>.from(e))
                .toList()
            : <Map<String, dynamic>>[];
        options.add(
          _OperationOption(
            id: operationDoc.id,
            name: name,
            categoryId: categoryDoc.id,
            categoryName: categoryName,
            price: price,
            mekanIds: mekanIds,
            defaultUserId: defaultUserId.isEmpty ? null : defaultUserId,
            defaultUserName: defaultUserName.isEmpty ? null : defaultUserName,
            malzemeKullan: malzemeKullan,
            malzemeler: malzemeler,
          ),
        );
      }
    }

    options.sort((a, b) => a.label.compareTo(b.label));
    return options;
  }

  Future<List<_UserOption>> _fetchUserOptions(String kurumkodu) async {
    final querySnapshot = await FirebaseFirestore.instance
        .collection('kullanicilar')
        .where('kurumkodu', isEqualTo: kurumkodu)
        .get();

    final users = querySnapshot.docs.map((doc) {
      final data = doc.data();
      final firstName = (data['adi'] ?? '').toString().trim();
      final lastName = (data['soyadi'] ?? '').toString().trim();
      final shortName = (data['kisaad'] ?? '').toString().trim();
      final fullName = [firstName, lastName].where((part) => part.isNotEmpty).join(' ');
      final displayName = shortName.isNotEmpty && fullName.isNotEmpty
          ? '$shortName • $fullName'
          : (shortName.isNotEmpty ? shortName : fullName);
      final safeDisplayName = displayName.isEmpty ? 'İsimsiz Kullanıcı' : displayName;
      return _UserOption(
        id: doc.id,
        displayName: safeDisplayName,
        shortLabel: shortName.isNotEmpty ? shortName : safeDisplayName,
      );
    }).toList()
      ..sort((a, b) => a.displayName.compareTo(b.displayName));

    return users;
  }

  Future<void> _showEditDetailsDialog(Map<String, dynamic> data) async {
    if (!_canUpdateStudent) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Bu işlem için yetkiniz yok.')),
        );
      }
      return;
    }
    final formKey = GlobalKey<FormState>();
    final nameController = TextEditingController(text: (data['adi'] ?? '').toString().trim());
    final surnameController = TextEditingController(text: (data['soyadi'] ?? '').toString().trim());
    final phoneController = TextEditingController(text: _resolvePhone(data));
    final addressController = TextEditingController(text: (data['adres'] ?? '').toString().trim());
    final noteController = TextEditingController(text: (data['aciklama'] ?? '').toString().trim());
    final birthDate = _parseDate(data['dogumtarihi']) ?? _parseTimestamp(data['dogumtarihi']);
    final birthDateController = TextEditingController(
      text: birthDate != null ? DateFormat('dd.MM.yyyy').format(birthDate) : '',
    );
    DateTime? selectedBirthDate = birthDate;
    String? genderValue = (data['cinsiyet'] ?? '').toString().trim().isEmpty
        ? null
        : (data['cinsiyet'] ?? '').toString().trim();

    final result = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Danışanı Güncelle'),
        content: SingleChildScrollView(
          child: Form(
            key: formKey,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextFormField(
                  controller: nameController,
                  decoration: const InputDecoration(labelText: 'Adı'),
                  textCapitalization: TextCapitalization.words,
                  validator: (value) => (value ?? '').trim().isEmpty ? 'Adı zorunlu' : null,
                ),
                const SizedBox(height: 12),
                TextFormField(
                  controller: surnameController,
                  decoration: const InputDecoration(labelText: 'Soyadı'),
                  textCapitalization: TextCapitalization.words,
                ),
                const SizedBox(height: 12),
                DropdownButtonFormField<String>(
                  value: genderValue,
                  decoration: const InputDecoration(labelText: 'Cinsiyet'),
                  items: const [
                    DropdownMenuItem(value: 'KADIN', child: Text('Kadın')),
                    DropdownMenuItem(value: 'ERKEK', child: Text('Erkek')),
                    DropdownMenuItem(value: 'BELİRTİLMEDİ', child: Text('Belirtilmedi')),
                  ],
                  onChanged: (value) => genderValue = value,
                  isExpanded: true,
                ),
                const SizedBox(height: 12),
                TextFormField(
                  controller: birthDateController,
                  readOnly: true,
                  decoration: const InputDecoration(labelText: 'Doğum Tarihi'),
                  onTap: () async {
                    final now = DateTime.now();
                    final initialDate = selectedBirthDate ?? now;
                    final picked = await showDatePicker(
                      context: context,
                      initialDate: initialDate,
                      firstDate: DateTime(1900),
                      lastDate: now,
                      helpText: 'Doğum tarihi seçin',
                    );
                    if (picked == null) {
                      return;
                    }
                    selectedBirthDate = picked;
                    birthDateController.text = DateFormat('dd.MM.yyyy').format(picked);
                  },
                ),
                const SizedBox(height: 12),
                TextFormField(
                  controller: phoneController,
                  decoration: const InputDecoration(labelText: 'Telefon'),
                  keyboardType: TextInputType.phone,
                ),
                const SizedBox(height: 12),
                TextFormField(
                  controller: addressController,
                  decoration: const InputDecoration(labelText: 'Adres'),
                  minLines: 2,
                  maxLines: 3,
                ),
                const SizedBox(height: 12),
                TextFormField(
                  controller: noteController,
                  decoration: const InputDecoration(labelText: 'Açıklama'),
                  minLines: 2,
                  maxLines: 4,
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Vazgeç'),
          ),
          FilledButton(
            onPressed: () {
              if (formKey.currentState?.validate() ?? false) {
                Navigator.pop(context, true);
              }
            },
            child: const Text('Kaydet'),
          ),
        ],
      ),
    );

    if (result != true) {
      return;
    }

    final updatedPayload = <String, dynamic>{
      'adi': toUpperCaseTr(nameController.text),
      'soyadi': toUpperCaseTr(surnameController.text),
      'adres': addressController.text.trim(),
      'aciklama': noteController.text.trim(),
    };
    final normalizedPhone = normalizePhone(phoneController.text.trim());
    updatedPayload['telefon'] = normalizedPhone;
    if (genderValue != null && genderValue!.isNotEmpty) {
      updatedPayload['cinsiyet'] = genderValue;
    }
    if (selectedBirthDate != null) {
      updatedPayload['dogumtarihi'] = DateFormat('yyyy-MM-dd').format(selectedBirthDate!);
    }

    await _danisanDoc.update(updatedPayload);
    if (!mounted) return;
    setState(() {
      _danisanData = {
        ...?_danisanData,
        ...updatedPayload,
      };
    });
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Danışan bilgileri güncellendi.')),
    );
  }

  Future<void> _showReservationWhatsAppActions(_ReservationEntry entry) async {
    final selected = await showModalBottomSheet<_ReservationWhatsAppAction>(
      context: context,
      builder: (sheetContext) {
        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                leading: const Icon(Icons.event_note_outlined),
                title: const Text('Randevu Kayıt Bildirimi'),
                onTap: () => Navigator.of(sheetContext)
                    .pop(_ReservationWhatsAppAction.reservationInfo),
              ),
              ListTile(
                leading: const Icon(Icons.notifications_active_outlined),
                title: const Text('Randevu Hatırlatma'),
                onTap: () => Navigator.of(sheetContext)
                    .pop(_ReservationWhatsAppAction.reminder),
              ),
            ],
          ),
        );
      },
    );
    if (selected == null) return;
    await _sendReservationViaWhatsApp(
      entry,
      isReminder: selected == _ReservationWhatsAppAction.reminder,
    );
  }

  Map<String, dynamic> _asStringMap(dynamic value) {
    if (value is Map<String, dynamic>) return value;
    if (value is Map) return Map<String, dynamic>.from(value);
    return const <String, dynamic>{};
  }

  Future<Map<String, dynamic>> _loadMessageTemplate({
    required bool isReminder,
  }) async {
    final kurumkodu = (kurum.data['kurumkodu'] ?? '').toString().trim();
    if (kurumkodu.isEmpty) {
      return const <String, dynamic>{};
    }
    try {
      final doc = await FirebaseFirestore.instance
          .collection('kurumlar')
          .doc(kurumkodu)
          .get();
      final data = doc.data() ?? const <String, dynamic>{};
      final settings = _asStringMap(data['settings']);
      final messageSettings = _asStringMap(settings['messageSettings']);
      final key = isReminder ? 'reminder' : 'reservation';
      return _asStringMap(messageSettings[key]);
    } catch (_) {
      return const <String, dynamic>{};
    }
  }

  String _resolveTemplateName({
    required String fullName,
    required String preferredName,
    required String format,
  }) {
    if (format == 'full') {
      return fullName.trim().isEmpty ? preferredName : fullName.trim();
    }
    String first = preferredName.trim();
    if (first.isEmpty) {
      final parts =
          fullName.trim().split(RegExp(r'\s+')).where((e) => e.isNotEmpty).toList();
      if (parts.isNotEmpty) {
        first = parts.first;
      }
    }
    return first.isNotEmpty ? first : 'Danışan';
  }

  String _buildReservationMessageFromTemplate({
    required _ReservationEntry entry,
    required String targetName,
    required bool isReminder,
    required Map<String, dynamic> template,
  }) {
    final salutation =
        (template['salutation'] ?? 'Sevgili').toString().trim();
    final includeOperation = template['includeOperation'] != false;
    final defaultBody = isReminder
        ? 'randevunuzu hatırlatırız.'
        : 'randevunuz oluşturulmuştur. Sağlıklı günler dileriz.';
    final body = (template['body'] ?? defaultBody).toString().trim();
    final dateLabel = _buildReservationDateLabel(entry);
    final timeLabel = _buildReservationStartTimeLabel(entry);
    final operationLabel = _buildReservationOperationsLabel(entry);
    final locationLabel = entry.locationName?.trim() ?? '';

    final lines = <String>[];
    final greeting = [
      if (salutation.isNotEmpty) salutation,
      targetName,
    ].join(' ').trim();
    if (greeting.isNotEmpty) {
      lines.add('$greeting,');
      lines.add('');
    }

    final opPrefix =
        includeOperation && operationLabel.isNotEmpty ? '$operationLabel ' : '';
    lines.add('$dateLabel tarihinde saat $timeLabel için $opPrefix$body');
    if (locationLabel.isNotEmpty) {
      lines.add('📍 $locationLabel');
    }
    return lines.join('\n').trim();
  }

  Future<void> _sendReservationViaWhatsApp(
    _ReservationEntry entry, {
    required bool isReminder,
  }) async {
    final phone = (_danisanData?['telefon'] ?? '').toString().trim();
    if (phone.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Danışanın telefon numarası kayıtlı değil.')),
      );
      return;
    }
    final template = await _loadMessageTemplate(isReminder: isReminder);
    final firstName = (_danisanData?['adi'] ?? '').toString().trim();
    final fullName = _resolveStudentName(_danisanData ?? const <String, dynamic>{});
    final nameFormat = (template['nameFormat'] ?? 'first').toString().trim();
    final targetName = _resolveTemplateName(
      fullName: fullName,
      preferredName: firstName,
      format: nameFormat,
    );
    final message = _buildReservationMessageFromTemplate(
      entry: entry,
      targetName: targetName,
      isReminder: isReminder,
      template: template,
    );

    final cleanPhone = phone.replaceAll(RegExp(r'[^0-9]'), '');
    _launchExternalUrl(
      'https://wa.me/$cleanPhone?text=${Uri.encodeComponent(message)}',
    );
  }

  void _sendLocationViaWhatsApp(String phone) {
    final d = Map<String, dynamic>.from(kurum.data as Map);
    final name =
        (d['kurumadi'] ?? d['name'] ?? '').toString().trim();
    final il = (d['il'] ?? '').toString().trim();
    final ilce =
        (d['district'] ?? d['ilce'] ?? '').toString().trim();
    final adres =
        (d['address'] ?? d['adres'] ?? '').toString().trim();
    final kurumPhone =
        (d['phone'] ?? d['ilgiliKisiTelefon'] ?? '').toString().trim();
    final lat = (d['latitude'] as num?)?.toDouble();
    final lng = (d['longitude'] as num?)?.toDouble();

    final sb = StringBuffer();
    if (name.isNotEmpty) {
      sb.writeln('🏢 $name');
      sb.writeln();
    }
    final adresParts =
        [adres, ilce, il].where((s) => s.isNotEmpty).toList();
    if (adresParts.isNotEmpty) {
      sb.writeln('📍 ${adresParts.join(', ')}');
    }
    if (kurumPhone.isNotEmpty) {
      sb.writeln('📞 $kurumPhone');
    }
    if (lat != null && lng != null) {
      if (adresParts.isNotEmpty || kurumPhone.isNotEmpty) {
        sb.writeln();
      }
      sb.write(
          '🗺️ https://www.google.com/maps/search/?api=1&query=$lat,$lng');
    }

    if (sb.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
              'Kurum konum bilgisi girilmemiş. Ayarlar > Konum bölümünden ekleyin.'),
        ),
      );
      return;
    }

    final cleanPhone = phone.replaceAll(RegExp(r'[^0-9]'), '');
    _launchExternalUrl(
      'https://wa.me/$cleanPhone?text=${Uri.encodeComponent(sb.toString())}',
    );
  }

  Widget _buildContactActions(String phone) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        IconButton(
          tooltip: 'Ara',
          onPressed: phone.isEmpty ? null : () => _launchExternalUrl('tel:$phone'),
          icon: const Icon(Icons.call, color: Colors.green),
        ),
        IconButton(
          tooltip: 'WhatsApp',
          onPressed: phone.isEmpty
              ? null
              : () => _launchExternalUrl(
                    'https://wa.me/${phone.replaceAll(RegExp(r'[^0-9]'), '')}',
                  ),
          icon: Image.asset(
            'assets/icons/whatsapp.png',
            width: 24,
            height: 24,
          ),
        ),
        IconButton(
          tooltip: 'Konum Gönder',
          onPressed:
              phone.isEmpty ? null : () => _sendLocationViaWhatsApp(phone),
          icon: const Icon(Icons.location_on_rounded, color: Colors.orange),
        ),
        if (!kIsWeb && _canAddToContacts)
          _savingToContacts
              ? const SizedBox(
                  width: 48,
                  height: 48,
                  child: Center(
                    child: SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                  ),
                )
              : IconButton(
                  tooltip: 'Rehbere Ekle',
                  onPressed: phone.isEmpty ? null : _addToContacts,
                  icon: const Icon(Icons.person_add_outlined),
                ),
      ],
    );
  }

  Future<void> _addToContacts() async {
    final data = _danisanData;
    if (data == null) return;

    final adi = (data['adi'] ?? '').toString().trim();
    final soyadi = (data['soyadi'] ?? '').toString().trim();
    final phone = _resolvePhone(data);
    if (phone.isEmpty) return;

    final prefs = await SharedPreferences.getInstance();
    final prefix = prefs.getString('contact_name_prefix') ?? '';
    final suffix = prefs.getString('contact_name_suffix') ?? '';

    final formattedFirst = '$prefix$adi';
    final formattedLast = suffix.isNotEmpty ? '$soyadi$suffix' : soyadi;

    // Duplicate kontrolü
    final granted = await FlutterContacts.requestPermission(readonly: false);
    if (!granted) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Rehber izni verilmedi.')),
      );
      return;
    }

    setState(() => _savingToContacts = true);

    try {
      final normalized = phone.replaceAll(RegExp(r'\D'), '');
      final short = normalized.length > 10 ? normalized.substring(normalized.length - 10) : normalized;

      final existing = await FlutterContacts.getContacts(withProperties: true);
      final duplicate = existing.any((c) => c.phones.any((p) {
        final d = p.number.replaceAll(RegExp(r'\D'), '');
        final s = d.length > 10 ? d.substring(d.length - 10) : d;
        return s == short;
      }));

      if (!mounted) return;

      if (duplicate) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('${[adi, soyadi].where((e) => e.isNotEmpty).join(' ')} zaten rehberde kayıtlı.'),
          ),
        );
        return;
      }

      final contact = Contact()
        ..name.first = formattedFirst
        ..name.last = formattedLast
        ..phones = [Phone(phone)];

      await FlutterContacts.insertContact(contact);

      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('${[adi, soyadi].where((e) => e.isNotEmpty).join(' ')} rehbere eklendi.'),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Rehbere eklenirken hata oluştu.')),
      );
    } finally {
      if (mounted) setState(() => _savingToContacts = false);
    }
  }

  Widget _buildProfileAvatar({required double radius}) {
    final diameter = radius * 2;
    return Stack(
      alignment: Alignment.center,
      children: [
        Container(
          width: diameter,
          height: diameter,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: Colors.grey.shade200,
            border: Border.all(color: Colors.black.withOpacity(0.04)),
          ),
          child: ClipOval(
            child: SizedBox(
              width: diameter,
              height: diameter,
              child: _buildPhotoContent(fit: BoxFit.cover),
            ),
          ),
        ),
        if (_photoLoading)
          Positioned.fill(
            child: DecoratedBox(
              decoration: const BoxDecoration(
                shape: BoxShape.circle,
                color: Colors.black26,
              ),
              child: const Center(
                child: SizedBox(
                  width: 28,
                  height: 28,
                  child: CircularProgressIndicator(strokeWidth: 2.5),
                ),
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildPhotoContent({BoxFit fit = BoxFit.cover}) {
    if (_photoUrl == null) {
      return _buildPhotoPlaceholder();
    }
    return Image.network(
      _photoUrl!,
      fit: fit,
      loadingBuilder: (context, child, loadingProgress) {
        if (loadingProgress == null) {
          return child;
        }
        final progress = loadingProgress.expectedTotalBytes != null
            ? loadingProgress.cumulativeBytesLoaded / loadingProgress.expectedTotalBytes!
            : null;
        return Stack(
          fit: StackFit.expand,
          children: [
            _buildPhotoPlaceholder(),
            Center(child: CircularProgressIndicator(value: progress)),
          ],
        );
      },
      errorBuilder: (_, __, ___) => _buildPhotoPlaceholder(),
    );
  }

  Widget _buildPhotoPlaceholder() {
    final theme = Theme.of(context);
    return Container(
      color: theme.colorScheme.surfaceVariant.withOpacity(
        theme.brightness == Brightness.dark ? 0.3 : 0.15,
      ),
      child: Center(
        child: Icon(
          Icons.person_outline,
          size: 48,
          color: theme.colorScheme.onSurface.withOpacity(0.5),
        ),
      ),
    );
  }

  Widget _buildPhotoPickerButton() {
    final isDisabled = _photoLoading || !_canUpdateStudent;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: isDisabled ? Colors.black26 : Colors.black54,
        shape: BoxShape.circle,
      ),
      child: IconButton(
        tooltip: 'Fotoğraf ekle',
        icon: const Icon(
          Icons.add_a_photo_outlined,
          color: Colors.white,
          size: 18,
        ),
        padding: EdgeInsets.zero,
        constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
        onPressed: isDisabled ? null : _showPhotoSourceSheet,
      ),
    );
  }

  Future<void> _showPhotoSourceSheet() async {
    if (!_canUpdateStudent || _photoLoading) {
      return;
    }
    final result = await showModalBottomSheet<ImageSource>(
      context: context,
      builder: (sheetContext) {
        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                leading: const Icon(Icons.photo_camera_outlined),
                title: const Text('Kamera'),
                onTap: () => Navigator.of(sheetContext).pop(ImageSource.camera),
              ),
              ListTile(
                leading: const Icon(Icons.photo_library_outlined),
                title: const Text('Galeri'),
                onTap: () => Navigator.of(sheetContext).pop(ImageSource.gallery),
              ),
            ],
          ),
        );
      },
    );
    if (result == null || !mounted) {
      return;
    }
    await _handlePhotoPick(result);
  }

  Future<void> _handlePhotoPick(ImageSource source) async {
    if (!_canUpdateStudent) {
      return;
    }
    final kurumkodu = (kurum.data['kurumkodu'] ?? '').toString();
    if (kurumkodu.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Kurum bilgisi bulunamadı.')),
      );
      return;
    }

    final picker = ImagePicker();
    final picked = await picker.pickImage(source: source);
    if (picked == null) {
      return;
    }

    final rawBytes = await picked.readAsBytes();
    final optimized = optimizeImageBytes(rawBytes, maxDimension: 1080, quality: 72);
    final ref = PhotoStorageService.studentProfileRef(kurumkodu, widget.id);

    setState(() {
      _photoLoading = true;
    });

    try {
      debugPrint('[Photo] upload profile start path=${ref.fullPath}');
      await ref.putData(
        optimized,
        SettableMetadata(contentType: 'image/jpeg'),
      );
      final downloadUrl = await ref.getDownloadURL();
      debugPrint('[Photo] upload profile done url=$downloadUrl');
      _profilePhotoCache[widget.id] = downloadUrl;
      if (!mounted) {
        return;
      }
      setState(() {
        _photoUrl = downloadUrl;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            source == ImageSource.camera ? 'Yeni fotoğraf kaydedildi.' : 'Fotoğraf güncellendi.',
          ),
        ),
      );
    } on FirebaseException catch (error) {
      if (!mounted) {
        return;
      }
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Fotoğraf yüklenemedi: ${error.message ?? 'Bilinmeyen hata'}')),
      );
    } finally {
      if (mounted) {
        setState(() {
          _photoLoading = false;
        });
      }
    }
  }

  Future<void> _deletePhoto({bool silent = false}) async {
    final kurumkodu = (kurum.data['kurumkodu'] ?? '').toString();
    if (kurumkodu.isEmpty) {
      return;
    }
    final ref = PhotoStorageService.studentProfileRef(kurumkodu, widget.id);
    setState(() {
      _photoLoading = true;
    });
    try {
      debugPrint('[Photo] delete profile start path=${ref.fullPath}');
      await ref.delete();
      debugPrint('[Photo] delete profile done path=${ref.fullPath}');
      _profilePhotoCache.remove(widget.id);
      if (!mounted) {
        return;
      }
      setState(() {
        _photoUrl = null;
      });
      if (!silent) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Fotoğraf silindi.')),
        );
      }
    } on FirebaseException catch (error) {
      if (!mounted) {
        return;
      }
      if (!silent && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Fotoğraf silinemedi: ${error.message ?? 'Bilinmeyen hata'}')),
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          _photoLoading = false;
        });
      }
    }
  }

  Future<void> _refreshPhoto(Map<String, dynamic> data) async {
    await _loadPhoto(data);
  }

  Future<void> _confirmDeleteStudent() async {
    if (_isDeletingStudent) {
      return;
    }
    final confirm = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Danışanı Arşivle'),
        content: const Text('Danışan aktif listeden kaldırılacak. Hesap hareketleri ve randevu geçmişi korunacak.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Vazgeç'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Sil'),
          ),
        ],
      ),
    );

    if (confirm != true) {
      return;
    }

    try {
      setState(() => _isDeletingStudent = true);

      await _danisanDoc.update({
        'arsivlendi': true, 'arsivlenmeZamani': FieldValue.serverTimestamp(),
        'arsivleyen': _currentUserId(),
      });

      if (!mounted) {
        return;
      }
      Get.snackbar(
        'Başarılı',
        'Danışan arşivlendi.',
        snackPosition: SnackPosition.BOTTOM,
        backgroundColor: Colors.green.shade600,
        colorText: Colors.white,
        margin: const EdgeInsets.all(16),
      );
      Navigator.of(context).pop(true);
    } catch (error) {
      if (!mounted) {
        return;
      }
      Get.snackbar(
        'Hata',
        'Danışan arşivlenemedi: $error',
        snackPosition: SnackPosition.BOTTOM,
        backgroundColor: Colors.red.shade600,
        colorText: Colors.white,
        margin: const EdgeInsets.all(16),
      );
    } finally {
      if (mounted) {
        setState(() => _isDeletingStudent = false);
      }
    }
  }

  Widget _buildPhoneInfoRow(String phone) {
    if (!_canViewContactInfo) {
      return _buildInfoRow('Telefon', '-');
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildInfoRow('Telefon', phone.isEmpty ? '-' : phone),
        if (phone.isNotEmpty) _buildContactActions(phone),
      ],
    );
  }

  Widget _buildInfoRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: const TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: Colors.black54,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            value.isEmpty ? '-' : value,
            style: const TextStyle(fontSize: 14),
          ),
        ],
      ),
    );
  }

  Widget _buildInfoGrid(
    BuildContext context,
    List<MapEntry<String, String>> entries,
  ) {
    final width = MediaQuery.of(context).size.width;
    final columnWidth = (width - 64) / 2;
    final useFullWidth = columnWidth < 200;

    return Wrap(
      spacing: 16,
      runSpacing: 4,
      children: entries
          .map(
            (entry) => SizedBox(
              width: useFullWidth ? double.infinity : columnWidth,
              child: _buildInfoRow(entry.key, entry.value),
            ),
          )
          .toList(),
    );
  }

  void _showPhotoDialog() {
    final url = _photoUrl;
    if (url == null || url.isEmpty) {
      return;
    }
    showGeneralDialog(
      context: context,
      barrierLabel: 'close',
      barrierDismissible: true,
      barrierColor: Colors.black87,
      pageBuilder: (context, _, __) {
        return GestureDetector(
          onTap: () => Navigator.of(context).pop(),
          child: Center(
            child: Hero(
              tag: 'danisan-photo-${widget.id}',
              child: InteractiveViewer(
                child: Image.network(
                  url,
                  fit: BoxFit.contain,
                  errorBuilder: (_, __, ___) => const Icon(
                    Icons.broken_image_outlined,
                    size: 120,
                    color: Colors.white70,
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildSectionCard({required Widget child}) {
    final theme = Theme.of(context);
    final backgroundColor = theme.brightness == Brightness.dark
        ? theme.colorScheme.surfaceVariant.withOpacity(0.3)
        : Colors.grey.shade50;
    return Card(
      elevation: 1,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      color: backgroundColor,
      surfaceTintColor: Colors.transparent,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: child,
      ),
    );
  }

  String _resolvePhone(Map<String, dynamic> data) {
    final primary = normalizePhone((data['telefon'] ?? '').toString());
    if (primary.isNotEmpty) {
      return primary;
    }
    return normalizePhone((data['ogrencitel'] ?? '').toString());
  }

  String _resolveStudentName(Map<String, dynamic> data) {
    final name = (data['adi'] ?? '').toString().trim();
    final surname = (data['soyadi'] ?? '').toString().trim();
    final fullName =
        [name, surname].where((part) => part.isNotEmpty).join(' ').trim();
    return fullName.isEmpty ? 'İsimsiz Danışan' : fullName;
  }

  DateTime? _parseDate(dynamic value) {
    if (value == null) return null;
    try {
      return DateFormat('yyyy-MM-dd').parse(value.toString());
    } catch (_) {
      return null;
    }
  }

  DateTime? _parseTimestamp(dynamic value) {
    if (value is Timestamp) {
      return value.toDate();
    }
    if (value is DateTime) {
      return value;
    }
    return null;
  }

  int _parseSequenceNo(dynamic value) {
    if (value is int) {
      return value;
    }
    return int.tryParse(value?.toString() ?? '') ?? 0;
  }

  String? _formatDateTime(DateTime? value) {
    if (value == null) {
      return null;
    }
    return DateFormat('dd.MM.yyyy HH:mm').format(value);
  }

  String _formatMinutes(int totalMinutes) {
    final normalizedMinutes = totalMinutes % (24 * 60);
    final hour = (normalizedMinutes ~/ 60).toString().padLeft(2, '0');
    final minute = (normalizedMinutes % 60).toString().padLeft(2, '0');
    return '$hour:$minute';
  }

  String _buildReservationTimeLabel(_ReservationEntry entry) {
    final date = entry.date;
    final dateLabel =
        date != null ? DateFormat('dd.MM.yyyy').format(date) : 'Tarih belirtilmedi';
    final startMinutes = entry.startMinutes;
    final endMinutes = entry.endMinutes;
    final timeLabel = startMinutes != null && endMinutes != null
        ? '${_formatMinutes(startMinutes)} - ${_formatMinutes(endMinutes)}'
        : 'Saat belirtilmedi';
    return '$dateLabel $timeLabel';
  }

  String _buildReservationDateLabel(_ReservationEntry entry) {
    final date = entry.date;
    return date != null
        ? DateFormat('dd.MM.yyyy').format(date)
        : 'Tarih belirtilmedi';
  }

  String _buildReservationStartTimeLabel(_ReservationEntry entry) {
    final startMinutes = entry.startMinutes;
    return startMinutes != null ? _formatMinutes(startMinutes) : 'Saat belirtilmedi';
  }

  String _buildReservationOperationsLabel(_ReservationEntry entry) {
    final operationNames = entry.operations
        .map((operation) => (operation.operationName ?? '').trim())
        .where((name) => name.isNotEmpty)
        .toList();
    if (operationNames.isEmpty) {
      final fallback = (entry.operationName ?? '').trim();
      return fallback.isNotEmpty ? fallback : 'İşlem belirtilmedi';
    }
    return operationNames.join(', ');
  }

  String _composeReservationMessage({
    required String name,
    required _ReservationEntry entry,
    required bool isReminder,
  }) {
    final dateLabel = _buildReservationDateLabel(entry);
    final timeLabel = _buildReservationStartTimeLabel(entry);
    final operationLabel = _buildReservationOperationsLabel(entry);

    return isReminder
        ? [
            'Sevgili $name.',
            '$dateLabel tarihinde saat $timeLabel için '
                '$operationLabel randevunuzu hatırlatırız.',
            'Sağlıklı günler dileriz.',
          ].join('\n')
        : [
            'Sevgili $name.',
            '$dateLabel tarihinde saat $timeLabel için '
                '$operationLabel randevunuz oluşturulmuştur.',
            'Sağlıklı günler dileriz.',
          ].join('\n');
  }

  Future<SmsServiceResult> _sendReservationInfoSms({
    required _ReservationSelection selection,
    required Map<String, dynamic> studentData,
    required List<_ReservationOperationData> operations,
  }) async {
    final kurumkodu = (kurum.data['kurumkodu'] ?? '').toString().trim();
    if (kurumkodu.isEmpty) {
      return SmsServiceResult(success: false, message: 'Kurum bilgisi bulunamadı.');
    }

    final providerId = (kurum.data['smsProviderId'] ?? '').toString().trim();
    if (providerId.isEmpty) {
      return SmsServiceResult(success: false, message: 'SMS sağlayıcısı tanımlı değil.');
    }

    final phone = _resolvePhone(studentData);
    if (phone.isEmpty) {
      return SmsServiceResult(success: false, message: 'Geçerli telefon numarası bulunamadı.');
    }

    final reservationEntry = _buildReservationEntryForSend(
      selection: selection,
      operations: operations,
    );
    final firstName = (studentData['adi'] ?? '').toString().trim();
    final fullName = _resolveStudentName(studentData);
    final targetName = firstName.isNotEmpty ? firstName : fullName;
    final message = _composeReservationMessage(
      name: targetName,
      entry: reservationEntry,
      isReminder: false,
    );

    return SmsService().sendSms(
      kurumId: kurumkodu,
      providerId: providerId,
      phones: [phone],
      message: message,
    );
  }

  Future<bool> _hasValidSmsProvider(String providerId) async {
    final trimmedId = providerId.trim();
    if (trimmedId.isEmpty) {
      return false;
    }
    try {
      final providerDoc = await FirebaseFirestore.instance
          .collection('sms_providers')
          .doc(trimmedId)
          .get();
      return providerDoc.exists;
    } catch (_) {
      return false;
    }
  }

  _ReservationEntry _buildReservationEntryForSend({
    required _ReservationSelection selection,
    required List<_ReservationOperationData> operations,
  }) {
    final primaryOperation = operations.isNotEmpty ? operations.first : null;
    return _ReservationEntry(
      id: '',
      date: selection.day,
      createdAt: null,
      updatedAt: null,
      locationName: selection.location.name,
      locationId: selection.location.id,
      operationName: primaryOperation?.operationName,
      operationId: primaryOperation?.operationId,
      operationCategoryId: primaryOperation?.operationCategoryId,
      operationCategoryName: primaryOperation?.operationCategoryName,
      operationPrice: primaryOperation?.operationPrice,
      operations: operations,
      assignedUserName: primaryOperation?.assignedUserName,
      assignedUserId: primaryOperation?.assignedUserId,
      createdByName: null,
      updatedByName: null,
      startMinutes: selection.startMinutes,
      endMinutes: selection.endMinutes,
    );
  }

  DateTime _buildDateTimeFromMinutes(DateTime day, int startMinutes) {
    return DateTime(
      day.year,
      day.month,
      day.day,
      startMinutes ~/ 60,
      startMinutes % 60,
    );
  }

  String _buildShortName(String name, String surname) {
    final trimmedName = name.trim();
    final trimmedSurname = surname.trim();
    final firstWord = trimmedName.isNotEmpty
        ? trimmedName.split(RegExp(r'\s+')).first
        : '';
    final surnameInitial =
        trimmedSurname.isNotEmpty ? trimmedSurname.substring(0, 1).toUpperCase() : '';
    if (firstWord.isEmpty && surnameInitial.isEmpty) {
      return '-';
    }
    if (surnameInitial.isEmpty) {
      return firstWord;
    }
    if (firstWord.isEmpty) {
      return surnameInitial;
    }
    return '$firstWord $surnameInitial';
  }

  String _resolveUserDisplayName(Map<dynamic, dynamic> userData) {
    final shortName = (userData['kisaad'] ?? '').toString().trim();
    if (shortName.isNotEmpty) {
      return shortName;
    }
    final first = (userData['adi'] ?? '').toString().trim();
    final last = (userData['soyadi'] ?? '').toString().trim();
    final fullName = [first, last].where((part) => part.isNotEmpty).join(' ');
    if (fullName.isNotEmpty) {
      return fullName;
    }
    return (userData['email'] ?? '').toString().trim();
  }

  String _shortenDisplayLabel(String value) {
    final trimmed = value.trim();
    if (trimmed.isEmpty) {
      return '';
    }
    final separatorIndex = trimmed.indexOf('•');
    if (separatorIndex == -1) {
      return trimmed;
    }
    return trimmed.substring(0, separatorIndex).trim();
  }

  String _paymentTypeLabel(_PaymentType type) {
    switch (type) {
      case _PaymentType.cash:
        return 'Nakit';
      case _PaymentType.card:
        return 'Kredi Kartı';
      case _PaymentType.transfer:
        return 'Havale/EFT';
    }
  }

  _PaymentType _parsePaymentType(String? raw) {
    switch ((raw ?? '').toLowerCase()) {
      case 'card':
        return _PaymentType.card;
      case 'transfer':
        return _PaymentType.transfer;
      case 'cash':
      default:
        return _PaymentType.cash;
    }
  }

  double _parsePrice(String value) {
    return _tryParsePrice(value, emptyAsZero: true) ?? 0;
  }

  double? _tryParsePrice(String value, {bool emptyAsZero = false}) {
    var normalized = value.trim().replaceAll(' ', '');
    if (normalized.isEmpty) {
      return emptyAsZero ? 0 : null;
    }
    if (normalized.contains(',')) {
      normalized = normalized.replaceAll('.', '').replaceAll(',', '.');
    } else if (RegExp(r'^\d{1,3}(\.\d{3})+$').hasMatch(normalized)) {
      normalized = normalized.replaceAll('.', '');
    }
    return double.tryParse(normalized);
  }

  double _parsePriceValue(dynamic value) {
    if (value is int) {
      return value.toDouble();
    }
    if (value is double) {
      return value;
    }
    return _parsePrice(value?.toString() ?? '');
  }

  String _formatPrice(double price) {
    if (price % 1 == 0) {
      final formatter = NumberFormat.decimalPattern('tr_TR')
        ..minimumFractionDigits = 0
        ..maximumFractionDigits = 0;
      return formatter.format(price);
    }
    final formatter = NumberFormat.decimalPattern('tr_TR')
      ..minimumFractionDigits = 2
      ..maximumFractionDigits = 2;
    return formatter.format(price);
  }

  Future<void> _launchExternalUrl(String url) async {
    final uri = Uri.parse(url);
    if (await launcher.canLaunchUrl(uri)) {
      await launcher.launchUrl(uri);
    }
  }
}

class _AccountStatementEntry {
  _AccountStatementEntry({
    required this.date,
    required this.label,
    required this.debit,
    required this.credit,
    this.balance = 0,
  });

  final DateTime? date;
  final String label;
  final double debit;
  final double credit;
  double balance;
}

class _ReservationEntry {
  const _ReservationEntry({
    required this.id,
    required this.date,
    required this.createdAt,
    required this.updatedAt,
    required this.locationName,
    required this.locationId,
    required this.operationName,
    required this.operationId,
    required this.operationCategoryId,
    required this.operationCategoryName,
    required this.operationPrice,
    required this.operations,
    required this.assignedUserName,
    required this.assignedUserId,
    required this.createdByName,
    required this.updatedByName,
    required this.startMinutes,
    required this.endMinutes,
  });

  final String id;
  final DateTime? date;
  final DateTime? createdAt;
  final DateTime? updatedAt;
  final String? locationName;
  final String? locationId;
  final String? operationName;
  final String? operationId;
  final String? operationCategoryId;
  final String? operationCategoryName;
  final double? operationPrice;
  final List<_ReservationOperationData> operations;
  final String? assignedUserName;
  final String? assignedUserId;
  final String? createdByName;
  final String? updatedByName;
  final int? startMinutes;
  final int? endMinutes;

  factory _ReservationEntry.fromSnapshot(
    QueryDocumentSnapshot<Map<String, dynamic>> snapshot,
  ) {
    final data = snapshot.data();
    final date = _readTimestamp(data['date']);
    final startMinutes = _readInt(data['startMinutes']) ??
        (date != null ? date.hour * 60 + date.minute : null);
    final endMinutes = _readInt(data['endMinutes']);
    final operations = _parseReservationOperations(data);
    final primaryOperation = operations.isNotEmpty ? operations.first : null;
    return _ReservationEntry(
      id: snapshot.id,
      date: date,
      createdAt: _readTimestamp(data['createdAt']),
      updatedAt: _readTimestamp(data['updatedAt']),
      locationName: (data['locationName'] ?? '').toString().trim(),
      locationId: (data['locationId'] ?? '').toString().trim(),
      operationName:
          primaryOperation?.operationName ?? (data['operationName'] ?? '').toString().trim(),
      operationId:
          primaryOperation?.operationId ?? (data['operationId'] ?? '').toString().trim(),
      operationCategoryId: primaryOperation?.operationCategoryId ??
          (data['operationCategoryId'] ?? '').toString().trim(),
      operationCategoryName: primaryOperation?.operationCategoryName ??
          (data['operationCategoryName'] ?? '').toString().trim(),
      operationPrice: primaryOperation?.operationPrice ?? _readDouble(data['operationPrice']),
      operations: operations,
      assignedUserName: primaryOperation?.assignedUserName ??
          (data['assignedUserName'] ?? '').toString().trim(),
      assignedUserId: primaryOperation?.assignedUserId ??
          (data['assignedUserId'] ?? '').toString().trim(),
      createdByName: (data['createdByName'] ?? '').toString().trim(),
      updatedByName: (data['updatedByName'] ?? '').toString().trim(),
      startMinutes: startMinutes,
      endMinutes: endMinutes ??
          (startMinutes != null ? startMinutes + _slotDurationMinutes : null),
    );
  }
}

class _ReservationSlot {
  const _ReservationSlot({
    required this.id,
    required this.customerId,
    required this.customerName,
    required this.locationName,
    required this.startMinutes,
    required this.endMinutes,
    required this.customerShortName,
    required this.assignedUserId,
    required this.assignedUserColor,
    required this.isBlocked,
  });

  final String id;
  final String customerId;
  final String customerName;
  final String locationName;
  final int startMinutes;
  final int endMinutes;
  final String customerShortName;
  final String? assignedUserId;
  final Color? assignedUserColor;
  final bool isBlocked;

  factory _ReservationSlot.fromSnapshot(
    QueryDocumentSnapshot<Map<String, dynamic>> snapshot,
  ) {
    final data = snapshot.data();
    final date = _readTimestamp(data['date']);
    final startMinutes = _readInt(data['startMinutes']) ??
        (date != null ? date.hour * 60 + date.minute : 0);
    final endMinutes = _readInt(data['endMinutes']) ?? startMinutes + _slotDurationMinutes;
    final customerName = (data['customerName'] ?? '').toString().trim();
    final rawShortName = (data['customerShortName'] ?? '').toString().trim();
    final derivedShortName = customerName.isNotEmpty
        ? _buildShortNameFromFullName(customerName)
        : '';
    final resolvedShortName = derivedShortName.isNotEmpty && derivedShortName != '-'
        ? derivedShortName
        : (rawShortName.isNotEmpty ? rawShortName : '-');
    var assignedUserId = (data['assignedUserId'] ?? '').toString().trim();
    if (assignedUserId.isEmpty) {
      final rawOperations = data['operations'];
      if (rawOperations is List) {
        for (final item in rawOperations) {
          if (item is Map) {
            final fallbackId = (item['assignedUserId'] ?? '').toString().trim();
            if (fallbackId.isNotEmpty) {
              assignedUserId = fallbackId;
              break;
            }
          }
        }
      }
    }
    final assignedUserName = (data['assignedUserName'] ?? '').toString().trim();
    final assignedUserColor = _readColor(data['assignedUserColor']) ??
        (assignedUserId.isNotEmpty
            ? _resolveUserColor(assignedUserId)
            : (assignedUserName.isNotEmpty ? _resolveUserColor(assignedUserName) : null));
    final status = (data['status'] ?? '').toString().trim();
    final customerId = (data['customerId'] ?? '').toString().trim();
    final isBlocked = status == 'blocked' || customerId == '__blocked__';
    return _ReservationSlot(
      id: snapshot.id,
      customerId: customerId,
      customerName: customerName,
      locationName: (data['locationName'] ?? '').toString().trim(),
      startMinutes: startMinutes,
      endMinutes: endMinutes,
      customerShortName: resolvedShortName,
      assignedUserId: assignedUserId.isNotEmpty ? assignedUserId : null,
      assignedUserColor: assignedUserColor,
      isBlocked: isBlocked,
    );
  }
}

class _MekanOption {
  const _MekanOption({
    required this.id,
    required this.name,
    required this.sequence,
  });

  final String id;
  final String name;
  final int sequence;
}

class _UserOption {
  const _UserOption({
    required this.id,
    required this.displayName,
    required this.shortLabel,
  });

  final String id;
  final String displayName;
  final String shortLabel;
}

class _OperationOption {
  const _OperationOption({
    required this.id,
    required this.name,
    required this.categoryId,
    required this.categoryName,
    required this.price,
    this.mekanIds = const [],
    this.defaultUserId,
    this.defaultUserName,
    this.packageInstanceId,
    this.packageCode,
    this.packageName,
    this.packageRemaining,
    this.packageTotal,
    this.packageDone,
    this.packageUnlimited,
    this.malzemeKullan = false,
    this.malzemeler = const [],
  });

  final String id;
  final String name;
  final String categoryId;
  final String categoryName;
  final double price;
  final List<String> mekanIds;
  final String? defaultUserId;
  final String? defaultUserName;
  final String? packageInstanceId;
  final String? packageCode;
  final String? packageName;
  final int? packageRemaining;
  final int? packageTotal;
  final int? packageDone;
  final bool? packageUnlimited;
  final bool malzemeKullan;
  final List<Map<String, dynamic>> malzemeler;

  String get label {
    if (categoryName.trim().isEmpty) {
      return name;
    }
    return '$categoryName • $name';
  }
}

class _StockProductOption {
  const _StockProductOption({
    required this.id,
    required this.name,
    required this.unit,
    required this.price,
    required this.stock,
  });

  final String id;
  final String name;
  final String unit;
  final double? price;
  final double? stock;

  String get label => '$name • $unit';
}

class _PackageDefinitionOption {
  const _PackageDefinitionOption({
    required this.id,
    required this.code,
    required this.name,
    required this.description,
    required this.price,
    required this.operations,
  });

  final String id;
  final String code;
  final String name;
  final String description;
  final double price;
  final List<_PackageDefinitionOperation> operations;

  factory _PackageDefinitionOption.fromSnapshot(
    QueryDocumentSnapshot<Map<String, dynamic>> snapshot,
  ) {
    final data = snapshot.data();
    final operations = _parsePackageDefinitionOperations(data['islemler']);
    return _PackageDefinitionOption(
      id: snapshot.id,
      code: (data['paketKodu'] ?? '').toString().trim(),
      name: (data['adi'] ?? '').toString().trim(),
      description: (data['aciklama'] ?? '').toString().trim(),
      price: _readDouble(data['fiyat']) ?? 0,
      operations: operations,
    );
  }
}

class _PackageDefinitionOperation {
  const _PackageDefinitionOperation({
    required this.operationId,
    required this.operationName,
    required this.categoryId,
    required this.categoryName,
    required this.sessionCount,
    required this.unlimited,
  });

  final String operationId;
  final String operationName;
  final String categoryId;
  final String categoryName;
  final int sessionCount;
  final bool unlimited;

  String get label {
    final category = categoryName.trim();
    if (category.isEmpty) {
      return operationName;
    }
    return '$category • $operationName';
  }

  Map<String, dynamic> toStudentMap() {
    final map = <String, dynamic>{
      'operationId': operationId,
      'operationName': operationName,
      'categoryId': categoryId,
      'categoryName': categoryName,
      'seansSayisi': sessionCount,
      'sinirsiz': unlimited,
      'yapilanSeans': 0,
    };
    if (!unlimited) {
      map['kalanSeans'] = sessionCount;
    }
    return map;
  }
}

class _StudentPackageItem {
  const _StudentPackageItem({
    required this.id,
    required this.code,
    required this.name,
    required this.description,
    required this.price,
    required this.startDate,
    required this.endDate,
    required this.unlimitedDuration,
    required this.status,
    required this.operations,
  });

  final String id;
  final String code;
  final String name;
  final String description;
  final double price;
  final DateTime startDate;
  final DateTime? endDate;
  final bool unlimitedDuration;
  final String status;
  final List<_StudentPackageOperation> operations;

  factory _StudentPackageItem.fromSnapshot(
    QueryDocumentSnapshot<Map<String, dynamic>> snapshot,
  ) {
    final data = snapshot.data();
    final startDate = _readTimestamp(data['baslamaTarihi']) ?? DateTime.now();
    final endDate = _readTimestamp(data['bitisTarihi']);
    return _StudentPackageItem(
      id: snapshot.id,
      code: (data['paketKodu'] ?? '').toString().trim(),
      name: (data['paketAdi'] ?? '').toString().trim(),
      description: (data['paketAciklama'] ?? '').toString().trim(),
      price: _readDouble(data['fiyat']) ?? 0,
      startDate: startDate,
      endDate: endDate,
      unlimitedDuration: (data['suresiz'] ?? false) == true,
      status: (data['durum'] ?? '').toString().trim(),
      operations: _parseStudentPackageOperations(data['islemler']),
    );
  }

  bool get hasUnlimitedSessions => operations.any((operation) => operation.unlimited);

  int get totalSessions => operations
      .where((operation) => !operation.unlimited)
      .fold(0, (total, op) => total + op.totalSessions);

  int get doneSessions =>
      operations.fold(0, (total, op) => total + op.doneSessions);

  int get remainingSessions => operations
      .where((operation) => !operation.unlimited)
      .fold(0, (total, op) => total + op.remainingSessions);

  bool get isDepleted => !hasUnlimitedSessions && remainingSessions <= 0;

  bool get isExpired {
    if (unlimitedDuration || endDate == null) {
      return false;
    }
    final today = DateUtils.dateOnly(DateTime.now());
    return endDate!.isBefore(today);
  }
}

class _StudentPackageOperation {
  const _StudentPackageOperation({
    required this.operationId,
    required this.operationName,
    required this.categoryId,
    required this.categoryName,
    required this.totalSessions,
    required this.doneSessions,
    required this.remainingSessions,
    required this.unlimited,
  });

  final String operationId;
  final String operationName;
  final String categoryId;
  final String categoryName;
  final int totalSessions;
  final int doneSessions;
  final int remainingSessions;
  final bool unlimited;

  factory _StudentPackageOperation.fromMap(Map<String, dynamic> map) {
    final totalSessions = _readInt(map['seansSayisi']) ?? 0;
    final doneSessions = _readInt(map['yapilanSeans']) ?? 0;
    var remainingSessions = _readInt(map['kalanSeans']) ?? (totalSessions - doneSessions);
    if (remainingSessions < 0) {
      remainingSessions = 0;
    }
    return _StudentPackageOperation(
      operationId: (map['operationId'] ?? '').toString().trim(),
      operationName: (map['operationName'] ?? '').toString().trim(),
      categoryId: (map['categoryId'] ?? '').toString().trim(),
      categoryName: (map['categoryName'] ?? '').toString().trim(),
      totalSessions: totalSessions,
      doneSessions: doneSessions,
      remainingSessions: remainingSessions,
      unlimited: (map['sinirsiz'] ?? false) == true,
    );
  }
}

class _ReservationOperationData {
  _ReservationOperationData({
    required this.operationId,
    required this.operationName,
    required this.operationCategoryId,
    required this.operationCategoryName,
    required this.operationPrice,
    required this.assignedUserId,
    required this.assignedUserName,
    required this.note,
    required this.packageInstanceId,
    required this.packageCode,
    required this.packageName,
    this.malzemeKullan = false,
    this.malzemeler = const [],
  });

  final String? operationId;
  final String? operationName;
  final String? operationCategoryId;
  final String? operationCategoryName;
  final double? operationPrice;
  final String? assignedUserId;
  final String? assignedUserName;
  final String? note;
  final String? packageInstanceId;
  final String? packageCode;
  final String? packageName;
  final bool malzemeKullan;
  final List<Map<String, dynamic>> malzemeler;

  factory _ReservationOperationData.fromMap(Map<String, dynamic> data) {
    final rawMalzemeler = data['malzemeler'];
    return _ReservationOperationData(
      operationId: (data['operationId'] ?? '').toString().trim(),
      operationName: (data['operationName'] ?? '').toString().trim(),
      operationCategoryId: (data['operationCategoryId'] ?? '').toString().trim(),
      operationCategoryName: (data['operationCategoryName'] ?? '').toString().trim(),
      operationPrice: _readDouble(data['operationPrice']),
      assignedUserId: (data['assignedUserId'] ?? '').toString().trim(),
      assignedUserName: (data['assignedUserName'] ?? '').toString().trim(),
      note: (data['note'] ?? data['aciklama'] ?? '').toString().trim(),
      packageInstanceId: (data['paketId'] ?? '').toString().trim(),
      packageCode: (data['paketKodu'] ?? '').toString().trim(),
      packageName: (data['paketAdi'] ?? '').toString().trim(),
      malzemeKullan: data['malzemeKullan'] == true,
      malzemeler: rawMalzemeler is List
          ? rawMalzemeler
              .whereType<Map>()
              .map((e) => Map<String, dynamic>.from(e))
              .toList()
          : const [],
    );
  }

  Map<String, dynamic> toMap() {
    return {
      'operationId': operationId,
      'operationName': operationName,
      'operationCategoryId': operationCategoryId,
      'operationCategoryName': operationCategoryName,
      'operationPrice': operationPrice,
      'assignedUserId': assignedUserId,
      'assignedUserName': assignedUserName,
      'note': note,
      'paketId': packageInstanceId,
      'paketKodu': packageCode,
      'paketAdi': packageName,
      'malzemeKullan': malzemeKullan,
      'malzemeler': malzemeler,
    };
  }
}

class _ReservationOperationDraft {
  _ReservationOperationDraft({
    this.operation,
    this.assignedUser,
    TextEditingController? priceController,
    TextEditingController? noteController,
    Key? key,
  })  : priceController = priceController ?? TextEditingController(),
        noteController = noteController ?? TextEditingController(),
        key = key ?? UniqueKey();

  _OperationOption? operation;
  _UserOption? assignedUser;
  final TextEditingController priceController;
  final TextEditingController noteController;
  final Key key;

  void dispose() {
    priceController.dispose();
    noteController.dispose();
  }
}

class _ReservationSelection {
  const _ReservationSelection({
    required this.day,
    required this.location,
    required this.startMinutes,
    required this.endMinutes,
  });

  final DateTime day;
  final _MekanOption location;
  final int startMinutes;
  final int endMinutes;
}

class _SessionHoursConfig {
  const _SessionHoursConfig({
    required this.startMinutes,
    required this.endMinutes,
    required this.intervalMinutes,
  });

  final int startMinutes;
  final int endMinutes;
  final int intervalMinutes;
}

class _TimeSlot {
  const _TimeSlot({
    required this.time,
    required this.startMinutes,
  });

  final TimeOfDay time;
  final int startMinutes;
}

const int _slotDurationMinutes = 30;

List<_TimeSlot> _buildTimeSlots({
  int startMinutes = 9 * 60,
  int endMinutes = 20 * 60,
  int intervalMinutes = _slotDurationMinutes,
}) {
  final slots = <_TimeSlot>[];
  final safeInterval = intervalMinutes > 0 ? intervalMinutes : _slotDurationMinutes;
  var minutes = startMinutes;
  final safeEnd =
      endMinutes > startMinutes ? endMinutes : startMinutes + safeInterval;
  while (minutes < safeEnd) {
    final normalizedMinutes = minutes % (24 * 60);
    slots.add(
      _TimeSlot(
        time: TimeOfDay(
          hour: normalizedMinutes ~/ 60,
          minute: normalizedMinutes % 60,
        ),
        startMinutes: minutes,
      ),
    );
    minutes += safeInterval;
  }
  return slots;
}

String _formatTimeLabel(TimeOfDay time) {
  final hour = time.hour.toString().padLeft(2, '0');
  final minute = time.minute.toString().padLeft(2, '0');
  return '$hour:$minute';
}

Map<String, _ReservationSlot> _buildReservationLookup(
  List<_ReservationSlot> reservations, {
  required int intervalMinutes,
}) {
  final lookup = <String, _ReservationSlot>{};
  final step = intervalMinutes > 0 ? intervalMinutes : _slotDurationMinutes;
  for (final reservation in reservations) {
    final endMinutes = reservation.endMinutes > reservation.startMinutes
        ? reservation.endMinutes
        : reservation.startMinutes + step;
    for (var slot = reservation.startMinutes;
        slot < endMinutes;
        slot += step) {
      lookup[_reservationKey(reservation.locationName, slot)] = reservation;
    }
  }
  return lookup;
}

String _weekdayKey(DateTime day) {
  switch (day.weekday) {
    case DateTime.monday:
      return 'mon';
    case DateTime.tuesday:
      return 'tue';
    case DateTime.wednesday:
      return 'wed';
    case DateTime.thursday:
      return 'thu';
    case DateTime.friday:
      return 'fri';
    case DateTime.saturday:
      return 'sat';
    case DateTime.sunday:
      return 'sun';
  }
  return 'mon';
}

Map<String, dynamic> _asMap(dynamic value) {
  if (value is Map<String, dynamic>) {
    return value;
  }
  if (value is Map) {
    return Map<String, dynamic>.from(value);
  }
  return {};
}

_SessionHoursConfig _resolveSessionHours(
  Map<String, dynamic> sessionHours,
  DateTime day,
) {
  final dayConfig = _asMap(sessionHours[_weekdayKey(day)]);
  final startMinutes = _readInt(dayConfig['startMinutes']) ?? 9 * 60;
  final rawEndMinutes = _readInt(dayConfig['endMinutes']) ?? 20 * 60;
  final intervalMinutes = _readInt(dayConfig['intervalMinutes']) ?? _slotDurationMinutes;
  final endNextDay =
      dayConfig['endNextDay'] == true || rawEndMinutes >= 24 * 60;
  final endMinutes =
      endNextDay ? rawEndMinutes + 24 * 60 : rawEndMinutes;
  final safeInterval = intervalMinutes > 0 ? intervalMinutes : _slotDurationMinutes;
  if (endMinutes <= startMinutes) {
    return _SessionHoursConfig(
      startMinutes: 9 * 60,
      endMinutes: 20 * 60,
      intervalMinutes: _slotDurationMinutes,
    );
  }
  return _SessionHoursConfig(
    startMinutes: startMinutes,
    endMinutes: endMinutes,
    intervalMinutes: safeInterval,
  );
}

String _reservationKey(String locationName, int slotStartMinutes) {
  return '$locationName-$slotStartMinutes';
}

bool _isSameReservationOwner(_ReservationSlot first, _ReservationSlot second) {
  final firstKey = first.customerId.isNotEmpty ? first.customerId : first.id;
  final secondKey = second.customerId.isNotEmpty ? second.customerId : second.id;
  return firstKey == secondKey;
}

const List<Color> _userColorPalette = [
  Color(0xFFB3E5FC),
  Color(0xFFC8E6C9),
  Color(0xFFFFF9C4),
  Color(0xFFFFCCBC),
  Color(0xFFD1C4E9),
  Color(0xFFFFE0B2),
  Color(0xFFB2DFDB),
  Color(0xFFFFDDE6),
];

Color _resolveUserColor(String userId) {
  if (userId.isEmpty) {
    return const Color(0xFFE0E0E0);
  }
  final index = userId.hashCode.abs() % _userColorPalette.length;
  return _userColorPalette[index];
}

int? _resolveUserColorValue(String? userId) {
  if (userId == null || userId.isEmpty) {
    return null;
  }
  return _resolveUserColor(userId).value;
}

Future<int?> _resolveUserColorValueFromProfile(String? userId) async {
  if (userId == null || userId.isEmpty) {
    return null;
  }
  try {
    final snapshot = await FirebaseFirestore.instance
        .collection('kullanicilar')
        .doc(userId)
        .get();
    final color = _readColor(snapshot.data()?['renk']);
    return color?.value ?? _resolveUserColorValue(userId);
  } catch (_) {
    return _resolveUserColorValue(userId);
  }
}

Color? _readColor(dynamic value) {
  if (value == null) {
    return null;
  }
  if (value is int) {
    return Color(value);
  }
  if (value is String) {
    final raw = value.trim().replaceAll('#', '');
    if (raw.isEmpty) {
      return null;
    }
    final normalized = raw.length == 6 ? 'FF$raw' : raw;
    final parsed = int.tryParse(normalized, radix: 16);
    if (parsed == null) {
      return null;
    }
    return Color(parsed);
  }
  return null;
}

Color _resolveForegroundColor(Color background, Color fallback) {
  final brightness = ThemeData.estimateBrightnessForColor(background);
  return brightness == Brightness.dark ? Colors.white : fallback;
}

String _buildShortNameFromFullName(String fullName) {
  final parts =
      fullName.trim().split(RegExp(r'\s+')).where((part) => part.isNotEmpty).toList();
  if (parts.isEmpty) {
    return '-';
  }
  final firstWord = parts.first;
  final lastInitial =
      parts.length > 1 ? parts.last.substring(0, 1).toUpperCase() : '';
  if (lastInitial.isEmpty) {
    return firstWord;
  }
  return '$firstWord $lastInitial';
}

class _ReservationTable extends StatefulWidget {
  const _ReservationTable({
    super.key,
    required this.selectedDay,
    required this.locations,
    required this.reservations,
    required this.sessionHours,
    required this.selectedLocationId,
    required this.selectedSlots,
    required this.onDayChanged,
    required this.onSlotTapped,
    required this.onReservationTap,
    required this.canBlock,
    required this.onBlockedCellTap,
    this.blockedSelectionId,
  });

  final DateTime selectedDay;
  final List<_MekanOption> locations;
  final List<_ReservationSlot> reservations;
  final Map<String, dynamic> sessionHours;
  final String? selectedLocationId;
  final Set<int> selectedSlots;
  final ValueChanged<DateTime> onDayChanged;
  final void Function(_MekanOption location, int startMinutes) onSlotTapped;
  final ValueChanged<_ReservationSlot> onReservationTap;
  final bool canBlock;
  final ValueChanged<_ReservationSlot> onBlockedCellTap;
  final String? blockedSelectionId;

  static const double _timeColumnWidth = 72;
  static const double _locationColumnWidth = 112;
  static const double _headerHeight = 44;
  static const double _rowHeight = 44;

  @override
  State<_ReservationTable> createState() => _ReservationTableState();
}

class _ReservationTableState extends State<_ReservationTable> {
  late final ScrollController _headerHorizontalController;
  late final ScrollController _bodyHorizontalController;

  @override
  void initState() {
    super.initState();
    _headerHorizontalController = ScrollController();
    _bodyHorizontalController = ScrollController();
    _bodyHorizontalController.addListener(_syncHeaderScroll);
  }

  @override
  void dispose() {
    _bodyHorizontalController.removeListener(_syncHeaderScroll);
    _bodyHorizontalController.dispose();
    _headerHorizontalController.dispose();
    super.dispose();
  }

  void _syncHeaderScroll() {
    if (!_headerHorizontalController.hasClients) {
      return;
    }
    _headerHorizontalController.jumpTo(_bodyHorizontalController.offset);
  }

  @override
  Widget build(BuildContext context) {
    final sessionConfig =
        _resolveSessionHours(widget.sessionHours, widget.selectedDay);
    final slots = _buildTimeSlots(
      startMinutes: sessionConfig.startMinutes,
      endMinutes: sessionConfig.endMinutes,
      intervalMinutes: sessionConfig.intervalMinutes,
    );
    final theme = Theme.of(context);
    final reservationLookup = _buildReservationLookup(
      widget.reservations,
      intervalMinutes: sessionConfig.intervalMinutes,
    );
    final borderColor = theme.colorScheme.outlineVariant.withOpacity(0.6);

    return Column(
      children: [
        _buildDateBar(context),
        const SizedBox(height: 12),
        Expanded(
          child: LayoutBuilder(
            builder: (context, _) {
              return Container(
                decoration: BoxDecoration(
                  color: theme.colorScheme.surface,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: borderColor),
                ),
                clipBehavior: Clip.antiAlias,
                child: Column(
                  children: [
                    _buildHeaderRow(context, borderColor),
                    Divider(
                      height: 1,
                      thickness: 0.6,
                      color: borderColor,
                    ),
                    Expanded(
                      child: SingleChildScrollView(
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            _buildTimeColumn(context, slots, borderColor),
                            Expanded(
                              child: SingleChildScrollView(
                                scrollDirection: Axis.horizontal,
                                controller: _bodyHorizontalController,
                                child: SizedBox(
                                  width: widget.locations.length *
                                      _ReservationTable._locationColumnWidth,
                                      child: Column(
                                        children: slots
                                            .map(
                                              (slot) => _buildLocationRow(
                                            context,
                                            slot,
                                            reservationLookup,
                                            sessionConfig.intervalMinutes,
                                            borderColor,
                                          ),
                                        )
                                        .toList(),
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _buildDateBar(BuildContext context) {
    final theme = Theme.of(context);
    final borderColor = theme.colorScheme.outlineVariant.withOpacity(0.6);
    final label = DateFormat('dd.MM.yyyy').format(widget.selectedDay);
    final dayLabel = DateFormat('EEEE', 'tr_TR').format(widget.selectedDay);
    final today = DateUtils.dateOnly(DateTime.now());
    final tomorrow = DateUtils.dateOnly(today.add(const Duration(days: 1)));
    String? daySuffix;
    if (DateUtils.isSameDay(widget.selectedDay, today)) {
      daySuffix = 'Bugün';
    } else if (DateUtils.isSameDay(widget.selectedDay, tomorrow)) {
      daySuffix = 'Yarın';
    }
    final dayLine = daySuffix == null ? dayLabel : '$dayLabel ($daySuffix)';

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(
        color: theme.colorScheme.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: borderColor),
      ),
      child: Row(
        children: [
          IconButton(
            icon: const Icon(Icons.chevron_left),
            tooltip: 'Önceki gün',
            onPressed: () =>
                widget.onDayChanged(widget.selectedDay.subtract(const Duration(days: 1))),
          ),
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  label,
                  textAlign: TextAlign.center,
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  dayLine,
                  textAlign: TextAlign.center,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
          IconButton(
            icon: const Icon(Icons.chevron_right),
            tooltip: 'Sonraki gün',
            onPressed: () =>
                widget.onDayChanged(widget.selectedDay.add(const Duration(days: 1))),
          ),
          IconButton(
            icon: const Icon(Icons.calendar_month_outlined),
            tooltip: 'Tarih seç',
            onPressed: () async {
              final picked = await showDatePicker(
                context: context,
                initialDate: widget.selectedDay,
                firstDate: DateTime(2000),
                lastDate: DateTime(2100),
              );
              if (picked != null) {
                widget.onDayChanged(DateUtils.dateOnly(picked));
              }
            },
          ),
        ],
      ),
    );
  }

  Widget _buildHeaderRow(BuildContext context, Color borderColor) {
    final theme = Theme.of(context);
    return SizedBox(
      height: _ReservationTable._headerHeight,
      child: Row(
        children: [
          Container(
            width: _ReservationTable._timeColumnWidth,
            height: _ReservationTable._headerHeight,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: theme.colorScheme.surfaceContainerHighest,
              border: Border(
                right: BorderSide(color: borderColor, width: 0.6),
              ),
            ),
            child: Text(
              'Saat',
              style: theme.textTheme.labelMedium?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              controller: _headerHorizontalController,
              physics: const NeverScrollableScrollPhysics(),
              child: SizedBox(
                width: widget.locations.length *
                    _ReservationTable._locationColumnWidth,
                child: Row(
                  children: widget.locations
                      .map(
                        (location) => Container(
                          width: _ReservationTable._locationColumnWidth,
                          height: _ReservationTable._headerHeight,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: theme.colorScheme.surfaceContainerHighest,
                            border: Border(
                              right: BorderSide(color: borderColor, width: 0.6),
                            ),
                          ),
                          child: Text(
                            location.name,
                            style: theme.textTheme.labelMedium?.copyWith(
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      )
                      .toList(),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTimeColumn(
    BuildContext context,
    List<_TimeSlot> slots,
    Color borderColor,
  ) {
    final theme = Theme.of(context);
    return Column(
      children: slots
          .map(
            (slot) => Container(
              width: _ReservationTable._timeColumnWidth,
              height: _ReservationTable._rowHeight,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: theme.colorScheme.surface,
                border: Border(
                  right: BorderSide(color: borderColor, width: 0.6),
                  bottom: BorderSide(color: borderColor, width: 0.6),
                ),
              ),
              child: Text(
                _formatTimeLabel(slot.time),
                style: theme.textTheme.labelSmall?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          )
          .toList(),
    );
  }

  Widget _buildLocationRow(
    BuildContext context,
    _TimeSlot slot,
    Map<String, _ReservationSlot> reservationLookup,
    int intervalMinutes,
    Color borderColor,
  ) {
    return SizedBox(
      height: _ReservationTable._rowHeight,
      child: Row(
        children: widget.locations.map((location) {
          final reservation =
              reservationLookup[_reservationKey(location.name, slot.startMinutes)];
          final step =
              intervalMinutes > 0 ? intervalMinutes : _slotDurationMinutes;
          final prevSlotStart = slot.startMinutes - step;
          final prevReservation =
              reservationLookup[_reservationKey(location.name, prevSlotStart)];
          final nextSlotStart = slot.startMinutes + step;
          final nextReservation =
              reservationLookup[_reservationKey(location.name, nextSlotStart)];
          final sameAsPrev = reservation != null &&
              prevReservation != null &&
              _isSameReservationOwner(prevReservation, reservation);
          final sameAsNext = reservation != null &&
              nextReservation != null &&
              _isSameReservationOwner(nextReservation, reservation);
          final isStart = reservation != null && !sameAsPrev;
          final isEnd = reservation != null && !sameAsNext;
          final isSelected = reservation == null &&
              widget.selectedLocationId == location.id &&
              widget.selectedSlots.contains(slot.startMinutes);
          return _buildReservationCell(
            context: context,
            location: location,
            slot: slot,
            reservation: reservation,
            isStart: isStart,
            isEnd: isEnd,
            showLabel: isStart,
            isSelected: isSelected,
            borderColor: borderColor,
          );
        }).toList(),
      ),
    );
  }

  Widget _buildReservationCell({
    required BuildContext context,
    required _MekanOption location,
    required _TimeSlot slot,
    required _ReservationSlot? reservation,
    required bool isStart,
    required bool isEnd,
    required bool showLabel,
    required bool isSelected,
    required Color borderColor,
  }) {
    final theme = Theme.of(context);
    final isBlocked = reservation?.isBlocked ?? false;
    final isBlockedSelected =
        isBlocked && reservation?.id == widget.blockedSelectionId;
    final baseCellColor = Color.lerp(
          theme.colorScheme.surface,
          theme.colorScheme.surfaceContainerHighest,
          0.12,
        ) ??
        theme.colorScheme.surface;
    final selectedColor = theme.colorScheme.primary.withValues(alpha: 0.15);
    final reservationColor =
        reservation?.assignedUserColor ?? theme.colorScheme.surfaceContainerHighest;
    Color cellColor;
    if (reservation == null) {
      cellColor = isSelected ? selectedColor : baseCellColor;
    } else if (isBlocked) {
      cellColor = isBlockedSelected
          ? theme.colorScheme.errorContainer.withValues(alpha: 0.35)
          : theme.colorScheme.surfaceContainerHighest;
    } else {
      // Use baseCellColor so inner DecoratedBox fills seamlessly (no semi-transparent gap)
      cellColor = baseCellColor;
    }
    final labelColor = reservation?.assignedUserColor != null && !isBlocked
        ? _resolveForegroundColor(reservationColor, theme.colorScheme.onSurface)
        : theme.colorScheme.onSurface;
    final displayName = reservation == null || isBlocked
        ? ''
        : (reservation.customerName.isNotEmpty
            ? reservation.customerName
            : reservation.customerShortName);
    final labelText = showLabel ? displayName : '';
    final cardRadius = reservation == null
        ? BorderRadius.circular(8)
        : isStart && isEnd
            ? BorderRadius.circular(8)
            : isStart
                ? const BorderRadius.only(
                    topLeft: Radius.circular(8),
                    topRight: Radius.circular(8),
                    bottomLeft: Radius.circular(2),
                    bottomRight: Radius.circular(2),
                  )
                : isEnd
                    ? const BorderRadius.only(
                        topLeft: Radius.circular(2),
                        topRight: Radius.circular(2),
                        bottomLeft: Radius.circular(8),
                        bottomRight: Radius.circular(8),
                      )
                    : BorderRadius.circular(2);
    final showShadow = reservation != null && !isBlocked && isStart;
    final bottomBorderColor =
        reservation != null && !isEnd ? Colors.transparent : borderColor;
    // Adjust padding so consecutive reservation cells appear merged
    final EdgeInsets cellPadding;
    if (reservation == null || isBlocked) {
      cellPadding = const EdgeInsets.symmetric(horizontal: 3, vertical: 1);
    } else if (isStart && isEnd) {
      cellPadding = const EdgeInsets.all(3);
    } else if (isStart) {
      cellPadding = const EdgeInsets.fromLTRB(3, 3, 3, 0);
    } else if (isEnd) {
      cellPadding = const EdgeInsets.fromLTRB(3, 0, 3, 3);
    } else {
      cellPadding = const EdgeInsets.symmetric(horizontal: 3);
    }
    return SizedBox(
      width: _ReservationTable._locationColumnWidth,
      height: _ReservationTable._rowHeight,
      child: Material(
        color: cellColor,
        child: InkWell(
          onTap: reservation == null
              ? () => widget.onSlotTapped(location, slot.startMinutes)
              : isBlocked
                  ? () => widget.onBlockedCellTap(reservation)
                  : () => widget.onReservationTap(reservation),
          child: Container(
            padding: cellPadding,
            decoration: BoxDecoration(
              border: Border(
                right: BorderSide(color: borderColor, width: 0.6),
                bottom: BorderSide(color: bottomBorderColor, width: 0.6),
              ),
            ),
            child: reservation == null
                ? const SizedBox.shrink()
                : isBlocked
                    ? (isStart
                        ? Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.lock_outline_rounded,
                                size: 12,
                                color: isBlockedSelected
                                    ? theme.colorScheme.error
                                    : theme.colorScheme.onSurfaceVariant,
                              ),
                              const SizedBox(width: 4),
                              Text(
                                'Kapalı',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.labelSmall?.copyWith(
                                  color: isBlockedSelected
                                      ? theme.colorScheme.error
                                      : theme.colorScheme.onSurfaceVariant,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ],
                          )
                        : const SizedBox.shrink())
                    : SizedBox.expand(
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            color: reservationColor,
                            borderRadius: cardRadius,
                            boxShadow: showShadow
                                ? [
                                    BoxShadow(
                                      color: Colors.black.withValues(alpha: 0.08),
                                      blurRadius: 6,
                                      offset: const Offset(0, 2),
                                    ),
                                  ]
                                : const [],
                          ),
                          child: Center(
                            child: Text(
                              labelText,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.labelSmall?.copyWith(
                                fontWeight: FontWeight.w700,
                                color: labelColor,
                              ),
                            ),
                          ),
                        ),
                      ),
          ),
        ),
      ),
    );
  }
}

DateTime? _readTimestamp(dynamic value) {
  if (value is Timestamp) {
    return value.toDate();
  }
  if (value is DateTime) {
    return value;
  }
  return null;
}

int? _readInt(dynamic value) {
  if (value is int) {
    return value;
  }
  return int.tryParse(value?.toString() ?? '');
}

double? _readDouble(dynamic value) {
  if (value is double) {
    return value;
  }
  if (value is int) {
    return value.toDouble();
  }
  final raw = value?.toString().trim();
  if (raw == null || raw.isEmpty) {
    return null;
  }
  final normalized = raw.replaceAll(',', '.');
  return double.tryParse(normalized);
}

List<_ReservationOperationData> _parseReservationOperations(Map<String, dynamic> data) {
  final operations = <_ReservationOperationData>[];
  final rawList = data['operations'];
  if (rawList is List) {
    for (final item in rawList) {
      if (item is Map) {
        operations.add(
          _ReservationOperationData.fromMap(Map<String, dynamic>.from(item)),
        );
      }
    }
  }
  if (operations.isNotEmpty) {
    return operations;
  }

  final legacyName = (data['operationName'] ?? '').toString().trim();
  if (legacyName.isEmpty) {
    return operations;
  }

  operations.add(
    _ReservationOperationData(
      operationId: (data['operationId'] ?? '').toString().trim(),
      operationName: legacyName,
      operationCategoryId: (data['operationCategoryId'] ?? '').toString().trim(),
      operationCategoryName: (data['operationCategoryName'] ?? '').toString().trim(),
      operationPrice: _readDouble(data['operationPrice']),
      assignedUserId: (data['assignedUserId'] ?? '').toString().trim(),
      assignedUserName: (data['assignedUserName'] ?? '').toString().trim(),
      note: (data['note'] ?? data['aciklama'] ?? '').toString().trim(),
      packageInstanceId: (data['paketId'] ?? '').toString().trim(),
      packageCode: (data['paketKodu'] ?? '').toString().trim(),
      packageName: (data['paketAdi'] ?? '').toString().trim(),
    ),
  );
  return operations;
}

List<_PackageDefinitionOperation> _parsePackageDefinitionOperations(dynamic raw) {
  if (raw is! List) {
    return [];
  }
  return raw
      .map((entry) {
        final map = entry is Map ? Map<String, dynamic>.from(entry) : <String, dynamic>{};
        return _PackageDefinitionOperation(
          operationId: (map['operationId'] ?? '').toString().trim(),
          operationName: (map['operationName'] ?? '').toString().trim(),
          categoryId: (map['categoryId'] ?? '').toString().trim(),
          categoryName: (map['categoryName'] ?? '').toString().trim(),
          sessionCount: _readInt(map['seansSayisi']) ?? 0,
          unlimited: (map['sinirsiz'] ?? false) == true,
        );
      })
      .where((operation) => operation.operationId.isNotEmpty)
      .toList();
}

List<_StudentPackageOperation> _parseStudentPackageOperations(dynamic raw) {
  if (raw is! List) {
    return [];
  }
  return raw
      .map((entry) {
        final map = entry is Map ? Map<String, dynamic>.from(entry) : <String, dynamic>{};
        return _StudentPackageOperation.fromMap(map);
      })
      .where((operation) => operation.operationId.isNotEmpty)
      .toList();
}

class _CustomPackageOp {
  _CustomPackageOp({
    required this.operationId,
    required this.operationName,
    required this.categoryId,
    required this.categoryName,
    required this.sessionCount,
    required this.unlimited,
    required this.unitPrice,
  });

  final String operationId;
  final String operationName;
  final String categoryId;
  final String categoryName;
  final int sessionCount;
  final bool unlimited;
  final double unitPrice;

  String get label {
    final cat = categoryName.trim();
    return cat.isEmpty ? operationName : '$cat • $operationName';
  }

  Map<String, dynamic> toStudentMap() {
    final map = <String, dynamic>{
      'operationId': operationId,
      'operationName': operationName,
      'categoryId': categoryId,
      'categoryName': categoryName,
      'seansSayisi': sessionCount,
      'sinirsiz': unlimited,
      'yapilanSeans': 0,
    };
    if (!unlimited) {
      map['kalanSeans'] = sessionCount;
    }
    return map;
  }
}
