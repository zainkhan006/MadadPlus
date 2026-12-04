import 'dart:async';
import 'dart:convert';
import 'dart:io' show Platform;
import 'dart:math' as math;

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:geolocator/geolocator.dart';
import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'emergency_outcome.dart';
import 'emergency_service.dart';
import 'job_photos.dart';
import 'package:image_picker/image_picker.dart';
import 'emergency_socket_service.dart';
import 'provider_notifier.dart';

// Reads the driving distance and time from an OSRM route response.
// Returns null when the response holds no route.
({double km, int minutes})? parseRoadEstimate(String body) {
  final routes = (jsonDecode(body) as Map<String, dynamic>)['routes'];
  if(routes is! List || routes.isEmpty) {
    return null;
  }
  final route = routes.first as Map;
  final metres = route['distance'];
  final seconds = route['duration'];
  if(metres is! num || seconds is! num) {
    return null;
  }
  var minutes = (seconds / 60).round();
  if(seconds > 0 && minutes == 0) {
    minutes = 1;
  }
  return (km: metres / 1000, minutes: minutes);
}

enum ProviderSortBy { rating, distance }

typedef _Coordinates = ({double lat, double lng});

enum EmergencyScreen {
  splash,
  onboarding,
  login,
  staffSignIn,
  otp,
  home,
  homeLocation,
  emergencyType,
  emergencyLocation,
  emergencySpeak,
  emergencyDetails,
  emergencyConfirm,
  emergencySearch,
  emergencyAssigned,
  emergencyBusy,
  emergencyEnRoute,
  emergencyApproaching,
  emergencyArrived,
  emergencyComplete,
  roleChoice,
  register,
  driverJob,
  services,
  requests,
  profile,
  tradeDetail,
  serviceDescription,
  serviceLocation,
  serviceSchedule,
  serviceConfirm,
  domesticJob,
  costReview,
  providerDashboard,
  providerIncoming,
  providerNameMatch,
  providerRequest,
  providerAccepted,
  providerEnRoute,
  providerJob,
  providerScan,
  providerPaid,
}

enum AccountPath { signIn, driver, user, provider }

enum DomesticJob {
  idle,
  searching,
  assigned,
  enRoute,
  inProgress,
  costReview,
  refused,
  presence,
  complete,
}

enum ProviderDuty { offline, available, onJob }

enum OfflineStage { none, reconnecting, notice, offline }

class EmergencyRequestState extends ChangeNotifier {
  static const double demoLatitude = 24.8140;
  static const double demoLongitude = 67.0308;
  static const geminiApiKey = String.fromEnvironment('GEMINI_API_KEY');
  static const geminiTranscribeModel = 'gemini-3.5-transcribe';
  static const geminiTextModel = 'gemini-3.5-flash';
  static const _mapServiceAgent = 'MadadPlus-mobile/1.0';
  static const _incidents = {'Cardiac', 'Accident', 'Injury', 'Medical'};
  static const _closedCallStatuses = {'COMPLETED', 'CANCELLED'};
  static const defaultHomeTitle = 'Karachi, DHA Phase 5';
  static const _homePlacesKey = 'homePlaces';
  static const _homeChosenKey = 'homeChosen';
  static const _providerSortKey = 'providerSort';
  static const _emergencyRequestsKey = 'emergencyRequests';
  static const _domesticHistoryKey = 'domesticHistory';
  static const _declinedJobsKey = 'declinedProviderJobs';
  static const _savedHospitalsKey = 'savedHospitals';
  static const _sessionKey = 'mobileSession';
  static const reconnectWait = Duration(seconds: 30);
  static const offlineNoticeTime = Duration(seconds: 3);

  EmergencyRequestState({
    JobPhotos? jobPhotos,
    EmergencyService? emergencyService,
    EmergencySocketService? socketService,
    ProviderNotifier? providerNotifier,
    String? demoUserId,
    Future<({double lat, double lng})?> Function()? positionReader,
    Future<http.Response> Function(Uri)? providerDistanceGet,
    Stream<bool>? radioStream,
  }) : jobPhotos = jobPhotos ?? JobPhotos(),
       _emergencyService = emergencyService ?? EmergencyService(),
       _emergencySocketService = socketService ?? EmergencySocketService(),
       _providerNotifier = providerNotifier,
       _positionReader = positionReader ?? _readPhonePosition,
       _providerDistanceGet = providerDistanceGet ?? _getProviderDistance,
       demoUserId = demoUserId ?? const String.fromEnvironment('DEMO_USER_ID') {
    loadSavedHospitals();
    _historyLoad = loadRequestHistory();
    sessionRestored = _restoreSession();
    _radioWatch = (radioStream ?? _phoneRadio()).listen(_radioChanged);
  }

  static Stream<bool> _phoneRadio() async* {
    if(Platform.environment['FLUTTER_TEST'] == 'true') {
      return;
    }
    final connectivity = Connectivity();
    yield _hasRadio(await connectivity.checkConnectivity());
    yield* connectivity.onConnectivityChanged.map(_hasRadio);
  }

  static bool _hasRadio(List<ConnectivityResult> results) {
    return results.contains(ConnectivityResult.wifi) ||
        results.contains(ConnectivityResult.mobile);
  }

  static Future<http.Response> _getProviderDistance(Uri uri) =>
      http.get(uri, headers: {'User-Agent': _mapServiceAgent});

  late final StreamSubscription<bool> _radioWatch;
  Timer? _offlineTimer;
  bool radioUp = true;
  OfflineStage offlineStage = OfflineStage.none;
  List<HospitalRow> savedHospitals = [];
  double? offlinePinLatitude;
  double? offlinePinLongitude;

  late final Future<void> _historyLoad;
  late final Future<void> sessionRestored;
  bool sessionLoading = true;
  AccountPath? _sessionRole;
  int _sessionGeneration = 0;
  bool _disposed = false;
  bool get hasSession => _sessionRole != null;
  bool openingRequest = false;
  String? openRequestNotice;
  final Map<String, DomesticJob> _savedDomesticStages = {};
  final EmergencyService _emergencyService;
  final EmergencySocketService _emergencySocketService;
  final ProviderNotifier? _providerNotifier;
  final String demoUserId;
  final Future<({double lat, double lng})?> Function() _positionReader;

  EmergencyScreen currentScreen = EmergencyScreen.splash;
  AccountPath accountPath = AccountPath.signIn;
  bool otpFromRegistration = false;
  String registerTrade = 'Plumber';

  String domesticTrade = 'Plumber';
  String domesticIssue = 'Pipe leak';
  Set<String> electricianFilters = {};
  String domesticSpecificIssue = 'Water leak';
  final JobPhotos jobPhotos;
  SharedPreferences? _photoPrefs;
  final draftPhotos = <DraftPhoto>[];
  final historyPhotos = <String, List<String>>{};
  String? photoSubmission;
  ImageSource? pendingPhotoSource;
  String? pendingPhotoPath;
  String get _draftKey => 'jobPhotoDraft:$callerUserId:$domesticTrade';
  String domesticDescription = '';
  String domesticAddress = '';
  double? domesticPinLatitude;
  double? domesticPinLongitude;
  DateTime? domesticScheduledAt;
  DomesticJob domesticJob = DomesticJob.idle;
  bool costFromProvider = false;
  bool costWaiting = false;
  String? settledCostRequestId;
  String? domesticNotice;
  String? amountOwed;
  String? providerPaidText;
  String? providerPaidBy;
  String? presenceCode;
  String? presenceNotice;
  bool presenceChecking = false;
  final List<({
    String id,
    String trade,
    String status,
    String issue,
    String address,
    String owed,
    DateTime? madeAt,
  })> domesticHistory = [];
  final List<({
    String id,
    String? address,
    String? happened,
    int? people,
    String status,
    DateTime? madeAt,
    String? details,
  })> emergencyRequests = [];
  String _historyOwnerId = '';

  List<ProviderRow> providers = [];
  bool providersLoading = false;
  String? providersError;
  ({ProviderSortBy by, bool ascending})? providerSort;
  final Future<http.Response> Function(Uri) _providerDistanceGet;
  // A null entry is a completed lookup with no usable road distance.
  final Map<_Coordinates, double?> _providerDistances = {};
  _Coordinates? _providerDistanceOrigin;
  int _providerDistanceGeneration = 0;
  bool _providerDistanceRunning = false;
  DateTime? _lastProviderDistanceRequest;
  String? staffSignInNotice;
  String? callerSignInNotice;
  String? signedInUserId;
  String? signedInUserName;
  String? signedInUserPhone;
  String? registerNotice;
  bool registerBusy = false;
  bool callerSignInBusy = false;
  ProviderRow? chosenProvider;
  DomesticBooking? domesticBooking;
  bool domesticSending = false;

  ProviderDuty providerDuty = ProviderDuty.available;
  bool providerFromProfile = false;
  bool providerDemo = false;
  String? providerTrade;
  ProviderRow? providerProfile;
  List<DomesticBooking> providerJobs = [];
  bool providerJobsLoading = false;
  final Set<String> declinedJobIds = {};
  String? openedJobId;
  String? activeJobId;
  String? finishedJobId;

  List<AmbulanceRow> driverAmbulances = [];
  String? driverId;
  String? driverAmbulanceLabel;
  String? driverAmbulanceStatus;
  EmergencyCall? driverCall;
  EmergencyCall? driverOffer;
  String? driverOfferNotice;
  double? driverOfferKm;
  int? driverOfferMinutes;
  bool driverOfferRouteLoading = false;
  bool driverLoading = false;
  String? driverError;
  AmbulanceRow? matchedDriver;
  ProviderRow? matchedProvider;
  List<ProviderRow> providerNameMatches = [];
  bool providerMatchCanCreate = false;
  String pendingProviderName = '';
  String pendingProviderPhone = '';
  String pendingProviderCnic = '';
  String pendingProviderAddressLine1 = '';
  String pendingProviderAddressLine2 = '';
  bool staffSignInBusy = false;

  final List<({String address, double latitude, double longitude})>
  homePlaces = [];
  String? homeAddress;
  double? homeLatitude;
  double? homeLongitude;
  String? locationProblem;

  double? pinLatitude;
  double? pinLongitude;
  String? resolvedAddress;
  String? selectedDetail;
  int? peopleNeedingHelp;
  String? additionalDetails;
  bool detailsFromSpeech = false;
  String? detailsNotice;
  String? requestId;
  EmergencyOutcome? outcome;
  EmergencyRequestResult? result;
  String? errorMessage;
  String? hospitalName;
  String? hospitalAddress;
  String? callerMessage;
  String? hospitalError;
  int routeLeg = 0;
  double? routeFromLat;
  double? routeFromLng;
  double? routeToLat;
  double? routeToLng;
  DateTime? routeStartedAt;
  List<LatLng>? routePoints;
  double routeDurationMs = 15000;
  String? routeError;
  double? driverAmbulanceLat;
  double? driverAmbulanceLng;
  int remainingSeconds = 15;
  bool isRequesting = false;
  bool isCompleting = false;

  Timer? _arrivalTimer;
  Timer? _routeTimer;
  bool _socketConnected = false;

  static const _hospitalLegStatuses = {
    'PICKED_UP',
    'EN_ROUTE_HOSPITAL',
    'ARRIVED',
  };

  double routeProgress() {
    final started = routeStartedAt;
    if(started == null) {
      return 0;
    }
    final raw = DateTime.now().difference(started).inMilliseconds / routeDurationMs;
    return raw.clamp(0.0, 1.0);
  }

  double straightLineKm(double fromLat, double fromLng, double toLat, double toLng) {
    const earthRadiusKm = 6371.0;
    final dLat = (toLat - fromLat) * math.pi / 180;
    final dLng = (toLng - fromLng) * math.pi / 180;
    final lat1 = fromLat * math.pi / 180;
    final lat2 = toLat * math.pi / 180;
    final x = math.pow(math.sin(dLat / 2), 2) +
        math.cos(lat1) * math.cos(lat2) * math.pow(math.sin(dLng / 2), 2);
    return 2 * earthRadiusKm * math.asin(math.sqrt(x));
  }

  double driveDurationMs(double fromLat, double fromLng, double toLat, double toLng) {
    final km = straightLineKm(fromLat, fromLng, toLat, toLng);
    return math.min(45000.0, math.max(8000.0, (km / 55) * 3600000));
  }

  void clearRoute() {
    _routeTimer?.cancel();
    _routeTimer = null;
    routeLeg = 0;
    routeFromLat = null;
    routeFromLng = null;
    routeToLat = null;
    routeToLng = null;
    routeStartedAt = null;
    routePoints = null;
    routeDurationMs = 15000;
    routeError = null;
  }

  void startRouteLeg({
    required int leg,
    required double? fromLat,
    required double? fromLng,
    required double? toLat,
    required double? toLng,
    DateTime? startedAt,
  }) {
    if(leg == 1 && routeLeg == 1) {
      return;
    }
    if(fromLat == null || fromLng == null || toLat == null || toLng == null) {
      clearRoute();
      routeError = 'The location was not sent.';
      notifyListeners();
      return;
    }

    _routeTimer?.cancel();
    routeLeg = leg;
    routeFromLat = fromLat;
    routeFromLng = fromLng;
    routeToLat = toLat;
    routeToLng = toLng;
    routePoints = [LatLng(fromLat, fromLng), LatLng(toLat, toLng)];
    routeDurationMs = driveDurationMs(fromLat, fromLng, toLat, toLng);
    final started = startedAt ?? DateTime.now();
    routeStartedAt = started;
    routeError = null;
    if(leg != 3 || Platform.environment['FLUTTER_TEST'] != 'true') {
      _routeTimer = Timer.periodic(const Duration(milliseconds: 50), (timer) {
        if(routeProgress() >= 1) {
          timer.cancel();
        }
        notifyListeners();
      });
    }
    notifyListeners();
    _loadRoadRoute(started, fromLat, fromLng, toLat, toLng);
  }

  void startDomesticTrip(DomesticBooking booking) {
    if(routeLeg == 3 && routeStartedAt != null) {
      return;
    }
    startRouteLeg(
      leg: 3,
      fromLat: booking.providerLat,
      fromLng: booking.providerLng,
      toLat: booking.lat,
      toLng: booking.lng,
      startedAt: booking.updatedAt,
    );
  }

  Future<void> _loadRoadRoute(
    DateTime startedAt,
    double fromLat,
    double fromLng,
    double toLat,
    double toLng,
  ) async {
    if(Platform.environment['FLUTTER_TEST'] == 'true') {
      return;
    }
    try {
      final response = await http
          .get(Uri.parse(
            'https://router.project-osrm.org/route/v1/driving/$fromLng,$fromLat;$toLng,$toLat?overview=full&geometries=geojson',
          ))
          .timeout(const Duration(seconds: 5));
      if(response.statusCode != 200) {
        throw Exception('OSRM request failed: ${response.statusCode}');
      }
      final routes = (jsonDecode(response.body) as Map<String, dynamic>)['routes'] as List;
      if(routes.isEmpty) {
        throw Exception('No route found');
      }
      if(!identical(routeStartedAt, startedAt)) {
        return;
      }
      final coordinates = routes.first['geometry']['coordinates'] as List;
      routePoints = [
        for(final point in coordinates)
          LatLng((point[1] as num).toDouble(), (point[0] as num).toDouble()),
      ];
      notifyListeners();
    } catch (error) {
      debugPrint('could not get a road route, so the ambulance will drive in a straight line: $error');
    }
  }

  void beginCallerLeg(EmergencyRequestResult incoming) {
    final ambulance = incoming.assignedAmbulance;
    startRouteLeg(
      leg: 1,
      fromLat: ambulance?.latitude,
      fromLng: ambulance?.longitude,
      toLat: incoming.pickupLatitude,
      toLng: incoming.pickupLongitude,
      startedAt: incoming.updatedAt,
    );
  }

  void syncDriverRoute() {
    final call = driverCall;
    if(call == null) {
      return;
    }
    if(_hospitalLegStatuses.contains(call.status)) {
      if(routeLeg == 2) {
        return;
      }
      startRouteLeg(
        leg: 2,
        fromLat: call.pickupLatitude,
        fromLng: call.pickupLongitude,
        toLat: call.hospitalLatitude,
        toLng: call.hospitalLongitude,
      );
      return;
    }
    startRouteLeg(
      leg: 1,
      fromLat: call.ambulanceLatitude ?? driverAmbulanceLat,
      fromLng: call.ambulanceLongitude ?? driverAmbulanceLng,
      toLat: call.pickupLatitude,
      toLng: call.pickupLongitude,
      startedAt: call.updatedAt,
    );
  }

  void updateRequest({
    required String requestId,
    required EmergencyOutcome outcome,
  }) {
    this.requestId = requestId;
    this.outcome = outcome;
    notifyListeners();
  }

  void goTo(EmergencyScreen screen) {
    currentScreen = screen;
    errorMessage = null;
    domesticNotice = null;
    if(screen == EmergencyScreen.requests) {
      openRequestNotice = null;
    }
    if(screen == EmergencyScreen.tradeDetail) _refreshProviderDistances();
    notifyListeners();
  }

  void resumeSession() {
    unawaited(refreshSavedHospitals());
    switch(_sessionRole) {
      case AccountPath.driver:
        unawaited(loadDriverPortal());
      case AccountPath.provider:
        unawaited(loadProviderJobs());
      case AccountPath.user:
        if(currentScreen == EmergencyScreen.domesticJob ||
            currentScreen == EmergencyScreen.costReview && !costFromProvider) {
          unawaited(_refreshOpenDomestic());
        }
        else {
          unawaited(_catchUpAfterReconnect());
        }
      default:
        break;
    }
  }

  String get callerUserId {
    final signedIn = signedInUserId?.trim() ?? '';
    if(signedIn.isNotEmpty) {
      return signedIn;
    }
    return demoUserId;
  }

  Future<void> _storeSession(AccountPath role, Map<String, Object?> account) async {
    _sessionRole = role;
    final generation = ++_sessionGeneration;
    final prefs = await SharedPreferences.getInstance();
    if(generation == _sessionGeneration) {
      await prefs.setString(
        _sessionKey,
        jsonEncode({'role': role.name, ...account}),
      );
    }
  }

  Future<void> _restoreSession() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_sessionKey);
      if(_disposed || currentScreen != EmergencyScreen.splash || raw == null) {
        return;
      }
      final account = jsonDecode(raw);
      if(account is! Map<String, dynamic> ||
          account['id'] is! String ||
          (account['id'] as String).trim().isEmpty) {
        return;
      }
      final id = account['id'] as String;
      switch(account['role']) {
        case 'user':
          final name = account['name'] as String?;
          final phone = account['phone'] as String?;
          await switchRequestHistory(id);
          if(_disposed) {
            return;
          }
          _sessionRole = AccountPath.user;
          signedInUserId = id;
          signedInUserName = name;
          signedInUserPhone = phone;
          accountPath = AccountPath.user;
          await loadHomePlaces();
          if(_disposed) {
            return;
          }
          currentScreen = EmergencyScreen.home;
          _readDomesticStages(prefs, id);
        case 'driver':
          final label = account['label'] as String?;
          _sessionRole = AccountPath.driver;
          accountPath = AccountPath.driver;
          driverId = id;
          driverAmbulanceLabel = label;
          currentScreen = EmergencyScreen.driverJob;
          _connectDriver(id);
        case 'provider':
          final profile = ProviderRow.fromJson(account);
          _sessionRole = AccountPath.provider;
          accountPath = AccountPath.provider;
          currentScreen = EmergencyScreen.providerDashboard;
          chooseProviderProfile(profile);
      }
    } on FormatException {
      // An unreadable saved session cannot identify an account.
    } on TypeError {
      // Treat an invalid account record like an absent session.
    } finally {
      sessionLoading = false;
      if(!_disposed) {
        notifyListeners();
      }
    }
  }

  void _saveProviderSession(ProviderRow provider) {
    unawaited(_storeSession(AccountPath.provider, {
      'id': provider.id,
      'name': provider.name,
      'status': provider.status,
      'rating': provider.rating,
      'inspectionFee': provider.inspectionFee,
      'specialisationId': provider.specialisationId,
      'specialisationName': provider.specialisationName,
      'lat': provider.latitude,
      'lng': provider.longitude,
    }));
  }

  Future<void> _forgetSession() async {
    _sessionRole = null;
    final generation = ++_sessionGeneration;
    final prefs = await SharedPreferences.getInstance();
    if(generation == _sessionGeneration) {
      await prefs.remove(_sessionKey);
    }
  }

  void signOutCaller() {
    unawaited(_forgetSession());
    reset();
    _emergencySocketService.disconnectDomestic();
    _offlineTimer?.cancel();
    _offlineTimer = null;
    offlineStage = OfflineStage.none;
    offlinePinLatitude = null;
    offlinePinLongitude = null;
    signedInUserId = null;
    signedInUserName = null;
    signedInUserPhone = null;
    homePlaces.clear();
    homeAddress = null;
    homeLatitude = null;
    homeLongitude = null;
    providerSort = null;
    _refreshProviderDistances();
    _historyOwnerId = '';
    emergencyRequests.clear();
    domesticHistory.clear();
    _savedDomesticStages.clear();
    domesticBooking = null;
    domesticJob = DomesticJob.idle;
    chosenProvider = null;
    domesticDescription = '';
    domesticAddress = '';
    domesticPinLatitude = null;
    domesticPinLongitude = null;
    domesticScheduledAt = null;
    _resetPhotoMemory();
    historyPhotos.clear();
    domesticSending = false;
    settledCostRequestId = null;
    costWaiting = false;
    amountOwed = null;
    presenceCode = null;
    presenceNotice = null;
    presenceChecking = false;
    openingRequest = false;
    openRequestNotice = null;
    accountPath = AccountPath.signIn;
    goTo(EmergencyScreen.login);
  }

  Future<void> submitCallerSignIn(String raw) async {
    if(callerSignInBusy) {
      return;
    }
    final typed = raw.trim();
    callerSignInNotice = null;
    if(typed.isEmpty) {
      callerSignInNotice = 'Enter the name or phone number you registered with.';
      notifyListeners();
      return;
    }

    callerSignInBusy = true;
    signedInUserId = null;
    signedInUserName = null;
    signedInUserPhone = null;
    notifyListeners();
    try {
      final callers = await _emergencyService.listCallers();
      CallerRow? match;
      for(final row in callers) {
        if(_sameStaffName(row.name, typed) || _sameStaffPhone(row.phone, typed)) {
          match = row;
          break;
        }
      }
      if(match == null) {
        callerSignInNotice =
            'Nobody was found with that name or number. Type the name you registered with, or your phone number.';
        return;
      }
      signedInUserId = match.id;
      signedInUserName = match.name;
      signedInUserPhone = match.phone;
      await switchRequestHistory(match.id);
      accountPath = AccountPath.signIn;
      unawaited(refreshSavedHospitals());
      otpFromRegistration = false;
      goTo(EmergencyScreen.otp);
    } on ApiException catch (error) {
      callerSignInNotice = error.message;
    } on TimeoutException {
      callerSignInNotice = 'The caller list took too long to load. Try again.';
    } catch (_) {
      callerSignInNotice = 'The caller list could not be loaded. Try again.';
    }
    finally {
      callerSignInBusy = false;
      notifyListeners();
    }
  }

  void continueDriverSignIn() {
    accountPath = AccountPath.driver;
    otpFromRegistration = false;
    matchedDriver = null;
    matchedProvider = null;
    staffSignInNotice = null;
    goTo(EmergencyScreen.staffSignIn);
  }

  void continueProviderSignIn() {
    accountPath = AccountPath.provider;
    otpFromRegistration = false;
    providerDemo = false;
    matchedDriver = null;
    matchedProvider = null;
    staffSignInNotice = null;
    goTo(EmergencyScreen.staffSignIn);
  }

  Future<void> submitStaffSignIn(String raw) async {
    if(staffSignInBusy) {
      return;
    }
    final typed = raw.trim();
    staffSignInNotice = null;
    matchedDriver = null;
    matchedProvider = null;
    if(typed.isEmpty) {
      staffSignInNotice = 'Enter the name or phone number you registered with.';
      notifyListeners();
      return;
    }

    staffSignInBusy = true;
    notifyListeners();
    try {
      if(accountPath == AccountPath.driver) {
        await loadDriverAmbulances();
        if(driverError != null) {
          return;
        }
        AmbulanceRow? match;
        for(final row in driverAmbulances) {
          if(_sameStaffName(row.driverName, typed) || _sameStaffPhone(row.driverPhone, typed)) {
            match = row;
            break;
          }
        }
        if(match == null) {
          staffSignInNotice = 'Nobody was found with that name or number.';
          return;
        }
        matchedDriver = match;
        goTo(EmergencyScreen.otp);
        return;
      }

      await loadProviders();
      if(providersError != null) {
        return;
      }
      ProviderRow? match;
      for(final row in providers) {
        if(_sameStaffName(row.name, typed) || _sameStaffPhone(row.phone, typed)) {
          match = row;
          break;
        }
      }
      if(match == null) {
        final letters = RegExp(r'[A-Za-z]');
        if(letters.hasMatch(typed)) {
          try {
            final matches = await _emergencyService.checkProviderName(name: typed);
            if(matches.isNotEmpty) {
              providerNameMatches = matches;
              providerMatchCanCreate = false;
              goTo(EmergencyScreen.providerNameMatch);
              return;
            }
          } on ApiException catch (error) {
            if(error.statusCode == 409) {
              final wanted = typed.trim().replaceAll(RegExp(r'\s+'), ' ').toLowerCase();
              for(final row in providers) {
                final saved = row.name.trim().replaceAll(RegExp(r'\s+'), ' ').toLowerCase();
                if(saved == wanted) {
                  matchedProvider = row;
                  goTo(EmergencyScreen.otp);
                  return;
                }
              }
            }
            staffSignInNotice = error.statusCode == 409
                ? 'Nobody was found with that name or number.'
                : error.message;
            return;
          } on TimeoutException {
            staffSignInNotice = 'The provider list took too long to load. Try again.';
            return;
          }
        }
        staffSignInNotice = 'Nobody was found with that name or number.';
        return;
      }
      matchedProvider = match;
      goTo(EmergencyScreen.otp);
    }
    finally {
      staffSignInBusy = false;
      notifyListeners();
    }
  }

  bool _sameStaffName(String? recorded, String typed) {
    final left = recorded?.trim().toLowerCase() ?? '';
    return left.isNotEmpty && left == typed.trim().toLowerCase();
  }

  bool _sameStaffPhone(String? recorded, String typed) {
    final left = _staffDigits(recorded ?? '');
    final right = _staffDigits(typed);
    return left.isNotEmpty && right.isNotEmpty && left == right;
  }

  String _staffDigits(String value) {
    return value.replaceAll(RegExp(r'\D'), '');
  }

  void openProviderDemo() {
    providerDemo = true;
    providerTrade = null;
    _emergencySocketService.disconnectProvider();
    providerProfile = null;
    providerJobs = [];
    declinedJobIds.clear();
    activeJobId = null;
    openedJobId = null;
    startProviderMode(fromProfile: false, demo: true);
  }

  void chooseAccount(AccountPath path) {
    accountPath = path;
    registerNotice = null;
    matchedProvider = null;
    goTo(EmergencyScreen.register);
  }

  void selectRegisterTrade(String trade) {
    registerTrade = trade;
    notifyListeners();
  }

  void continueRegistration() {
    otpFromRegistration = true;
    goTo(EmergencyScreen.otp);
  }

  Future<void> registerCaller(String name, String phone) async {
    if(registerBusy) {
      return;
    }
    final typedName = name.trim();
    final typedPhone = phone.trim();
    registerNotice = null;
    if(typedName.isEmpty || typedPhone.isEmpty) {
      registerNotice = 'Enter your name and phone number.';
      notifyListeners();
      return;
    }

    registerBusy = true;
    notifyListeners();
    try {
      final created = await _emergencyService.registerCaller(
        name: typedName,
        phone: typedPhone,
      );
      signedInUserId = created.id;
      signedInUserName = created.name;
      signedInUserPhone = created.phone;
      await switchRequestHistory(created.id);
      continueRegistration();
      unawaited(refreshSavedHospitals());
    } on ApiException catch (error) {
      registerNotice = error.message;
    } on TimeoutException {
      registerNotice = 'Creating your account took too long. Try again.';
    } catch (_) {
      registerNotice = 'Your account could not be created. Try again.';
    }
    finally {
      registerBusy = false;
      notifyListeners();
    }
  }

  Future<void> registerDriver(String name, String phone, String ambulance) async {
    if(registerBusy) {
      return;
    }
    final typedName = name.trim();
    final typedPhone = phone.trim();
    final typedAmbulance = ambulance.trim();
    registerNotice = null;
    if(typedName.isEmpty || typedPhone.isEmpty || typedAmbulance.isEmpty) {
      registerNotice = 'Enter your name, phone number, and ambulance number.';
      notifyListeners();
      return;
    }

    registerBusy = true;
    notifyListeners();
    try {
      matchedDriver = await _emergencyService.registerDriver(
        name: typedName,
        phone: typedPhone,
        ambulanceLabel: typedAmbulance,
      );
      continueRegistration();
    } on ApiException catch (error) {
      registerNotice = error.message;
    } on TimeoutException {
      registerNotice = 'Creating your account took too long. Try again.';
    } catch (_) {
      registerNotice = 'Your account could not be created. Try again.';
    }
    finally {
      registerBusy = false;
      notifyListeners();
    }
  }

  Future<void> registerProvider(
    String name,
    String phone,
    String cnic, [
    String addressLine1 = '',
    String addressLine2 = '',
  ]) async {
    if(registerBusy) {
      return;
    }
    final typedName = name.trim();
    final typedPhone = phone.trim();
    final typedCnic = cnic.trim();
    final typedLine1 = addressLine1.trim();
    final typedLine2 = addressLine2.trim();
    registerNotice = null;
    if(typedName.isEmpty || typedPhone.isEmpty || typedCnic.isEmpty) {
      registerNotice = 'Enter your name, phone number, and CNIC.';
      notifyListeners();
      return;
    }

    registerBusy = true;
    notifyListeners();
    try {
      final matches = await _emergencyService.checkProviderName(
        name: typedName,
        trade: registerTrade,
      );
      if(matches.isNotEmpty) {
        pendingProviderName = typedName;
        pendingProviderPhone = typedPhone;
        pendingProviderCnic = typedCnic;
        pendingProviderAddressLine1 = typedLine1;
        pendingProviderAddressLine2 = typedLine2;
        providerNameMatches = matches;
        providerMatchCanCreate = true;
        goTo(EmergencyScreen.providerNameMatch);
        return;
      }
      await _createProvider(
        typedName,
        typedPhone,
        typedCnic,
        typedLine1,
        typedLine2,
      );
    } on ApiException catch (error) {
      registerNotice = error.message;
    } on TimeoutException {
      registerNotice = 'Creating your account took too long. Try again.';
    } catch (_) {
      registerNotice = 'Your account could not be created. Try again.';
    }
    finally {
      registerBusy = false;
      notifyListeners();
    }
  }

  Future<void> _createProvider(
    String name,
    String phone,
    String cnic,
    String addressLine1,
    String addressLine2,
  ) async {
    matchedProvider = await _emergencyService.registerProvider(
      name: name,
      phone: phone,
      cnic: cnic,
      trade: registerTrade,
      addressLine1: addressLine1,
      addressLine2: addressLine2,
    );
    continueRegistration();
  }

  Future<void> confirmProviderRegistration() async {
    if(registerBusy) {
      return;
    }
    registerNotice = null;
    registerBusy = true;
    notifyListeners();
    try {
      await _createProvider(
        pendingProviderName,
        pendingProviderPhone,
        pendingProviderCnic,
        pendingProviderAddressLine1,
        pendingProviderAddressLine2,
      );
    } on ApiException catch (error) {
      registerNotice = error.message;
    } on TimeoutException {
      registerNotice = 'Creating your account took too long. Try again.';
    } catch (_) {
      registerNotice = 'Your account could not be created. Try again.';
    }
    finally {
      registerBusy = false;
      notifyListeners();
    }
  }

  void chooseExistingProvider(ProviderRow provider) {
    providerNameMatches = [];
    _saveProviderSession(provider);
    chooseProviderProfile(provider);
    startProviderMode(fromProfile: false);
  }

  void chooseSignInProvider(ProviderRow provider) {
    providerNameMatches = [];
    matchedProvider = provider;
    goTo(EmergencyScreen.otp);
  }

  void verifyCode() {
    if(accountPath == AccountPath.driver) {
      final matched = matchedDriver;
      if(matched != null) {
        final id = matched.driverId;
        if(id != null && id.isNotEmpty) {
          unawaited(_storeSession(AccountPath.driver, {
            'id': id,
            'label': matched.label,
          }));
        }
        chooseDriverAmbulance(matched);
        goTo(EmergencyScreen.driverJob);
        return;
      }
      openDriverPortal();
      return;
    }

    if(accountPath == AccountPath.provider) {
      final matched = matchedProvider;
      if(otpFromRegistration && matched == null) {
        startProviderMode(fromProfile: false);
        return;
      }
      if(matched != null) {
        _saveProviderSession(matched);
        chooseProviderProfile(matched);
        startProviderMode(fromProfile: false, demo: true);
        return;
      }
      openProviderDemo();
      return;
    }

    final id = signedInUserId;
    if(id != null && id.isNotEmpty) {
      unawaited(_storeSession(AccountPath.user, {
        'id': id,
        'name': signedInUserName,
        'phone': signedInUserPhone,
      }));
      unawaited(loadHomePlaces());
      unawaited(_loadDomesticStages(id));
    }
    goTo(EmergencyScreen.home);
  }

  void backFromOtp() {
    if(otpFromRegistration) {
      goTo(EmergencyScreen.register);
      return;
    }
    if(accountPath == AccountPath.driver || accountPath == AccountPath.provider) {
      goTo(EmergencyScreen.staffSignIn);
      return;
    }

    goTo(EmergencyScreen.login);
  }

  void showDomesticNotice(String notice) {
    domesticNotice = notice;
    notifyListeners();
  }

  void openTrade(String trade) {
    domesticTrade = trade;
    domesticIssue = trade == 'Plumber' ? 'Pipe leak' : 'Other';
    electricianFilters = {};
    domesticSpecificIssue = 'Water leak';
    _resetPhotoMemory();
    chosenProvider = null;
    _restorePhotoDraft();
    loadProviders();
    goTo(EmergencyScreen.tradeDetail);
  }

  Iterable<ProviderRow> get _filteredProvidersForTrade {
    final trade = domesticTrade.toLowerCase();
    return providers.where((row) {
      final name = row.specialisationName?.toLowerCase() ?? '';
      if(trade == 'electrician') {
        if(name != 'electrician' && name != 'ac technician') {
          return false;
        }
        return electricianFilters.isEmpty || electricianFilters.contains(name);
      }
      return name == trade;
    });
  }

  List<ProviderRow> get providersForTrade {
    final filtered = _filteredProvidersForTrade.toList();
    final sort = providerSort;
    if(sort == null ||
        (sort.by == ProviderSortBy.distance &&
            filtered.any(providerDistanceLoading))) {
      return filtered;
    }
    final indexed = filtered.indexed.toList();
    indexed.sort((left, right) {
      final a = sort.by == ProviderSortBy.rating
          ? left.$2.rating
          : providerDistanceMetres(left.$2);
      final b = sort.by == ProviderSortBy.rating
          ? right.$2.rating
          : providerDistanceMetres(right.$2);
      if(a == null && b != null) return 1;
      if(a != null && b == null) return -1;
      final comparison = a == null || b == null ? 0 : a.compareTo(b);
      if(comparison == 0) return left.$1.compareTo(right.$1);
      return sort.ascending ? comparison : -comparison;
    });
    return [for(final entry in indexed) entry.$2];
  }

  Future<void> applyProviderSort(ProviderSortBy by, {required bool ascending}) async {
    providerSort = (by: by, ascending: ascending);
    final owner = _sessionRole == AccountPath.user ? signedInUserId : null;
    notifyListeners();
    if(owner != null) {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        '$_providerSortKey:$owner',
        '${by.name}:${ascending ? 'asc' : 'desc'}',
      );
    }
  }

  static _Coordinates? _coordinates(double? lat, double? lng) {
    if(lat == null || lng == null || !lat.isFinite || !lng.isFinite ||
        lat.abs() > 90 || lng.abs() > 180) {
      return null;
    }
    return (lat: lat, lng: lng);
  }

  double? providerDistanceMetres(ProviderRow provider) =>
      _providerDistances[_coordinates(provider.latitude, provider.longitude)];

  bool providerDistanceLoading(ProviderRow provider) {
    final destination = _coordinates(provider.latitude, provider.longitude);
    return _providerDistanceOrigin != null && destination != null &&
        !_providerDistances.containsKey(destination);
  }

  void _refreshProviderDistances({bool retryUnavailable = false}) {
    final origin = _coordinates(homeLatitude, homeLongitude);
    if(origin != _providerDistanceOrigin) {
      _providerDistanceOrigin = origin;
      _providerDistanceGeneration++;
      _providerDistances.clear();
    }
    if(currentScreen != EmergencyScreen.tradeDetail || origin == null ||
        providersLoading) return;
    if(retryUnavailable) _providerDistances.removeWhere((_, metres) => metres == null);
    if(!_providerDistanceRunning &&
        _filteredProvidersForTrade.any(providerDistanceLoading)) {
      _providerDistanceRunning = true;
      unawaited(_loadProviderDistances());
    }
  }

  Future<void> _loadProviderDistances() async {
    try {
      while(!_disposed && !providersLoading &&
          currentScreen == EmergencyScreen.tradeDetail) {
        final origin = _providerDistanceOrigin;
        if(origin == null) break;
        final destinations = {
          for(final provider in _filteredProvidersForTrade)
            if(providerDistanceLoading(provider))
              _coordinates(provider.latitude, provider.longitude)!,
        }.take(20).toList();
        if(destinations.isEmpty) break;
        await _loadProviderDistanceBatch(
          origin, destinations, _providerDistanceGeneration,
        );
        if(!_disposed) notifyListeners();
      }
    } finally {
      _providerDistanceRunning = false;
    }
  }

  Future<void> _loadProviderDistanceBatch(
    _Coordinates origin,
    List<_Coordinates> destinations,
    int generation,
  ) async {
    bool isCurrent() => !_disposed &&
        generation == _providerDistanceGeneration &&
        currentScreen == EmergencyScreen.tradeDetail;
    if(!isCurrent()) return;

    List<dynamic>? distances;
    try {
      final last = _lastProviderDistanceRequest;
      if(last != null) {
        final delay = const Duration(seconds: 1) - DateTime.now().difference(last);
        if(delay > Duration.zero) await Future<void>.delayed(delay);
      }
      if(!isCurrent()) return;

      final coordinates = [origin, ...destinations]
          .map((point) => '${point.lng},${point.lat}').join(';');
      final indices = List.generate(destinations.length, (index) => index + 1);
      final uri = Uri.parse(
        'https://router.project-osrm.org/table/v1/driving/$coordinates'
        '?sources=0&destinations=${indices.join(';')}&annotations=distance',
      );
      _lastProviderDistanceRequest = DateTime.now();
      final response = await _providerDistanceGet(uri)
          .timeout(const Duration(seconds: 5));
      if(!isCurrent()) return;
      final result = jsonDecode(response.body);
      if(result is Map) {
        if(result['code'] == 'NoSegment' && destinations.length > 1) {
          final middle = destinations.length ~/ 2;
          await _loadProviderDistanceBatch(origin, destinations.sublist(0, middle), generation);
          await _loadProviderDistanceBatch(origin, destinations.sublist(middle), generation);
          return;
        }
        final matrix = result['distances'];
        if(response.statusCode == 200 && result['code'] == 'Ok' &&
            matrix is List && matrix.length == 1 &&
            matrix.first is List && matrix.first.length == destinations.length) {
          distances = matrix.first as List;
        }
      }
    } on Exception {
      // A route lookup can fail independently of the provider list.
    }
    if(!isCurrent()) return;
    for(var index = 0; index < destinations.length; index++) {
      final metres = distances?[index];
      _providerDistances[destinations[index]] =
          metres is num && metres.isFinite && metres >= 0 ? metres.toDouble() : null;
    }
  }

  List<String> get providerTradeNames {
    final names = <String>[];
    for(final provider in providers) {
      final name = provider.specialisationName;
      if(name == null || name.isEmpty) {
        continue;
      }
      final alreadyListed = names.any(
        (listed) => listed.toLowerCase() == name.toLowerCase(),
      );
      if(alreadyListed) {
        continue;
      }
      names.add(name);
    }
    return names;
  }

  List<ProviderRow> providersForSignInTrade(String trade) {
    final wanted = trade.toLowerCase();
    return providers
        .where((row) => row.specialisationName?.toLowerCase() == wanted)
        .toList();
  }

  void chooseProviderTrade(String trade) {
    providerTrade = trade;
    notifyListeners();
  }

  void clearProviderTrade() {
    providerTrade = null;
    notifyListeners();
  }

  Future<void> loadProviders() async {
    providersLoading = true;
    providersError = null;
    notifyListeners();

    try {
      providers = await _emergencyService.listProviders();
    } on ApiException catch (error) {
      providersError = error.message;
    } on TimeoutException {
      providersError = 'The provider list took too long to load. Try again.';
    } catch (_) {
      providersError = 'The provider list could not be loaded. Try again.';
    } finally {
      providersLoading = false;
      _refreshProviderDistances(retryUnavailable: providersError == null);
      notifyListeners();
    }
  }

  void chooseProvider(ProviderRow provider) {
    chosenProvider = provider;
    unawaited(savePhotoDraft());
    notifyListeners();
  }

  void setDomesticDescription(String value) {
    domesticDescription = value;
    unawaited(savePhotoDraft());
  }

  void setDomesticPin({
    required double latitude,
    required double longitude,
    required String address,
  }) {
    domesticPinLatitude = latitude;
    domesticPinLongitude = longitude;
    domesticAddress = address;
    unawaited(savePhotoDraft());
    notifyListeners();
  }

  String get domesticRequestText {
    final typed = domesticDescription.trim();
    return [
      domesticIssue,
      if(domesticTrade == 'Plumber') domesticSpecificIssue,
      if(typed.isNotEmpty) typed,
    ].join(' · ');
  }

  double? get currentInspectionFee {
    return activeJob?.inspectionFee ??
        domesticBooking?.inspectionFee ??
        chosenProvider?.inspectionFee;
  }

  String get inspectionFeeText {
    final fee = currentInspectionFee;
    return fee == null ? 'x' : 'Rs. ${fee.toStringAsFixed(0)}';
  }

  void selectDomesticIssue(String issue) {
    domesticIssue = issue;
    unawaited(savePhotoDraft());
    notifyListeners();
  }

  void setElectricianFilters(Set<String> trades) {
    electricianFilters = trades;
    final chosen = chosenProvider;
    if(chosen != null &&
        !providersForTrade.any((row) => row.id == chosen.id)) {
      chosenProvider = null;
    }
    _refreshProviderDistances();
    notifyListeners();
  }

  void selectSpecificIssue(String issue) {
    domesticSpecificIssue = issue;
    unawaited(savePhotoDraft());
    notifyListeners();
  }

  void _resetPhotoMemory() {
    draftPhotos.clear();
    photoSubmission = null;
    pendingPhotoSource = null;
    pendingPhotoPath = null;
  }

  void _restorePhotoDraft() {
    final raw = _photoPrefs?.getString(_draftKey);
    if (raw == null || callerUserId.isEmpty) return;
    final data = jsonDecode(raw) as Map;
    photoSubmission = data['submission'];
    draftPhotos.addAll((data['photos'] as List).cast<Map>().map(DraftPhoto.fromJson));
    pendingPhotoPath = data['preview'];
    if (data['source'] != null) pendingPhotoSource = ImageSource.values.byName(data['source']);
    domesticIssue = data['issue'];
    domesticSpecificIssue = data['specific'];
    domesticDescription = data['description'];
    domesticAddress = data['address'];
    domesticPinLatitude = data['lat'];
    domesticPinLongitude = data['lng'];
    domesticScheduledAt = DateTime.tryParse(data['schedule'] ?? '');
    if (data['provider'] != null) chosenProvider = ProviderRow.fromJson(Map<String,dynamic>.from(data['provider']));
  }

  Future<void> savePhotoDraft() async {
    if (photoSubmission == null || callerUserId.isEmpty) return;
    final key = _draftKey;
    final provider = chosenProvider;
    final snapshot = jsonEncode({
      'submission': photoSubmission, 'photos': draftPhotos.map((p) => p.toJson()).toList(),
      'source': pendingPhotoSource?.name, 'preview': pendingPhotoPath,
      'description': domesticDescription, 'issue': domesticIssue, 'specific': domesticSpecificIssue,
      'address': domesticAddress, 'lat': domesticPinLatitude, 'lng': domesticPinLongitude,
      'schedule': domesticScheduledAt?.toIso8601String(),
      if (provider != null) 'provider': {
        'id':provider.id, 'name':provider.name, 'status':provider.status, 'rating': provider.rating,
        'inspectionFee':provider.inspectionFee, 'specialisationId':provider.specialisationId,
        'specialisationName':provider.specialisationName, 'lat':provider.latitude, 'lng':provider.longitude,
        'addressLine1':provider.addressLine1, 'addressLine2':provider.addressLine2, 'phone':provider.phone,
      },
    });
    final prefs = _photoPrefs ??= await SharedPreferences.getInstance();
    await prefs.setString(key, snapshot);
  }

  Future<void> beginPhoto(ImageSource source) async {
    photoSubmission ??= newPhotoId();
    pendingPhotoSource = source;
    pendingPhotoPath = null;
    await savePhotoDraft();
  }

  Future<void> finishPreview() async {
    if (draftPhotos.isEmpty && !domesticSending) {
      final key = _draftKey;
      _resetPhotoMemory();
      await _photoPrefs?.remove(key);
      return;
    }
    pendingPhotoSource = null;
    pendingPhotoPath = null;
    await savePhotoDraft();
  }

  Future<void> confirmPhoto(XFile file) async {
    final submission = photoSubmission!;
    final photo = await jobPhotos.keep(file, submission);
    if (photoSubmission != submission) {
      await jobPhotos.discard(photo);
      return;
    }
    draftPhotos.add(photo);
    await finishPreview();
    notifyListeners();
  }

  Future<void> removePhoto(DraftPhoto photo) async {
    draftPhotos.remove(photo);
    if (draftPhotos.isEmpty && !domesticSending) {
      await finishPreview();
    } else {
      await savePhotoDraft();
    }
    notifyListeners();
    await jobPhotos.discard(photo);
  }

  void scheduleDomestic(DateTime? scheduledAt) {
    domesticScheduledAt = scheduledAt;
    unawaited(savePhotoDraft());
    notifyListeners();
  }

  Future<void> confirmDomestic({Future<bool?> Function(int number)? retryPhoto}) async {
    if(domesticSending) {
      return;
    }

    final provider = chosenProvider;
    final userId = callerUserId;
    if(userId.isEmpty) {
      showDomesticNotice(
        'The demo user id is missing, so the booking was not sent. '
        'Run the app with --dart-define=DEMO_USER_ID.',
      );
      return;
    }
    if(provider == null || provider.specialisationId == null) {
      showDomesticNotice('Choose a provider before booking.');
      return;
    }

    domesticSending = true;
    domesticNotice = null;
    notifyListeners();

    final submission = photoSubmission;
    final generation = _sessionGeneration;
    bool stillHere() => !_disposed && generation == _sessionGeneration && submission == photoSubmission;
    try {
      final photos = List.of(draftPhotos);
      for (final (index, photo) in photos.indexed) {
        while (!photo.uploaded) {
          try {
            await jobPhotos.upload(submission!, photo);
          } catch (_) {
            if (!stillHere()) return;
            final retry = await retryPhoto?.call(index + 1);
            if (!stillHere() || retry == null) return;
            if (retry) continue;
            await removePhoto(photo);
            break;
          }
          if (!stillHere()) return;
          photo.uploaded = true;
          await savePhotoDraft();
        }
      }
      if (!stillHere()) return;
      final booking = await _emergencyService.createDomesticRequest(
        userId: userId,
        providerId: provider.id,
        specialisationId: provider.specialisationId!,
        description: domesticRequestText,
        address: domesticAddress.trim(),
        lat: domesticPinLatitude,
        lng: domesticPinLongitude,
        scheduledAt: domesticScheduledAt,
        photoSubmission: submission,
        photoIds: draftPhotos.map((p) => p.id).toList(),
      );
      if (!stillHere()) return;
      historyPhotos[booking.requestId] = booking.photoIds;
      domesticBooking = booking;
      final existing = domesticHistory.indexWhere(
        (item) => item.id.isNotEmpty && item.id == booking.requestId,
      );
      final ongoing = (
        id: booking.requestId,
        trade: domesticTrade,
        status: 'Ongoing',
        issue: domesticRequestText,
        address: domesticAddress.trim(),
        owed: '',
        madeAt: existing >= 0
            ? domesticHistory[existing].madeAt
            : DateTime.now(),
      );
      if(existing >= 0) {
        domesticHistory[existing] = ongoing;
      }
      else {
        domesticHistory.add(ongoing);
      }
      await saveDomesticHistory();
      if (!stillHere()) return;
      if (submission != null) {
        final files = List.of(draftPhotos);
        await _photoPrefs?.remove(_draftKey);
        if (!stillHere()) return;
        _resetPhotoMemory();
        for (final file in files) {
          unawaited(jobPhotos.discard(file).catchError((Object _) {}));
        }
      }
      domesticJob = DomesticJob.searching;
      _connectDomestic(booking.requestId);
      currentScreen = EmergencyScreen.domesticJob;
    } on ApiException catch (error) {
      if (stillHere()) domesticNotice = error.message;
    } on TimeoutException {
      if (stillHere()) domesticNotice = 'The server did not answer in time. Try again.';
    } catch (_) {
      if (stillHere()) domesticNotice = 'The booking could not be sent. Try again.';
    } finally {
      if (!_disposed && generation == _sessionGeneration) {
        domesticSending = false;
        notifyListeners();
      }
    }
  }

  void _connectDomestic(String id) {
    final generation = _sessionGeneration;
    _emergencySocketService.connectDomestic(
      requestId: id,
      onBooking: (booking, [event = '']) {
        if(generation == _sessionGeneration && domesticBooking?.requestId == id) {
          _receiveUserBooking(booking, event);
        }
      },
    );
  }

  Future<void> _refreshOpenDomestic() async {
    final owner = signedInUserId;
    final id = domesticBooking?.requestId;
    if(owner == null || id == null) {
      return;
    }
    final generation = _sessionGeneration;
    final before = currentScreen;
    try {
      final booking = await _emergencyService.loadDomesticRequest(id);
      if(!_disposed && generation == _sessionGeneration &&
          currentScreen == before && domesticBooking?.requestId == id &&
          booking.requestId == id && booking.userId == owner) {
        final eventAt = domesticBooking?.updatedAt;
        if(eventAt == null || booking.updatedAt == null ||
            !booking.updatedAt!.isBefore(eventAt)) {
          _receiveUserBooking(booking);
        }
      }
    } catch (_) {
      // Keep the current screen and let the socket reconnect.
    }
  }

  bool canOpenEmergency(String id, String status) =>
      _sessionRole == AccountPath.user &&
      id.isNotEmpty &&
      !_closedCallStatuses.contains(status);

  bool canOpenDomestic(String id, String status) =>
      _sessionRole == AccountPath.user && id.isNotEmpty &&
      (status == 'Ongoing' || _savedDomesticStages.containsKey(id));

  String _domesticStagePrefix(String owner) => 'domesticStage:$owner:';

  Future<void> _loadDomesticStages(String owner) async {
    final prefs = await SharedPreferences.getInstance();
    if(!_disposed && hasSession && signedInUserId == owner) {
      _readDomesticStages(prefs, owner);
      notifyListeners();
    }
  }

  void _readDomesticStages(SharedPreferences prefs, String owner) {
    final prefix = _domesticStagePrefix(owner);
    _savedDomesticStages.clear();
    for(final key in prefs.getKeys().where((key) => key.startsWith(prefix))) {
      final stage = prefs.getString(key);
      if(stage == DomesticJob.inProgress.name || stage == DomesticJob.presence.name) {
        _savedDomesticStages[key.substring(prefix.length)] =
            stage == DomesticJob.presence.name ? DomesticJob.presence : DomesticJob.inProgress;
      }
    }
  }

  Future<void> _saveDomesticStage(String id, DomesticJob? stage) async {
    final owner = signedInUserId;
    if(_sessionRole != AccountPath.user || owner == null) {
      return;
    }
    if(stage == null) {
      _savedDomesticStages.remove(id);
    }
    else {
      _savedDomesticStages[id] = stage;
    }
    final prefs = await SharedPreferences.getInstance();
    final key = '${_domesticStagePrefix(owner)}$id';
    if(stage == null) {
      await prefs.remove(key);
    }
    else {
      await prefs.setString(key, stage.name);
    }
  }

  Future<void> openSavedCallerRequest(String id, {required bool emergency}) async {
    final owner = signedInUserId;
    if(_sessionRole != AccountPath.user || owner == null || openingRequest ||
        currentScreen != EmergencyScreen.requests) {
      return;
    }
    if(emergency
        ? !emergencyRequests.any((item) =>
            item.id == id && canOpenEmergency(id, item.status))
        : !domesticHistory.any((item) =>
            item.id == id && canOpenDomestic(id, item.status))) {
      return;
    }
    final generation = _sessionGeneration;
    openingRequest = true;
    openRequestNotice = null;
    notifyListeners();
    try {
      if(emergency) {
        final call = await _emergencyService.loadEmergencyRequest(id);
        if(!_canOpenRequest(generation)) {
          return;
        }
        if(call.requestId != id ||
            (call.callerPhone != null && signedInUserPhone != null &&
                !_sameStaffPhone(call.callerPhone, signedInUserPhone!))) {
          openRequestNotice = 'This request could not be opened.';
          return;
        }
        _showSavedEmergency(call);
      }
      else {
        final booking = await _emergencyService.loadDomesticRequest(id);
        if(!_canOpenRequest(generation)) {
          return;
        }
        if(booking.requestId != id || booking.userId != owner) {
          openRequestNotice = 'This request could not be opened.';
          return;
        }
        final info = domesticHistory.firstWhere((item) => item.id == id);
        final previous = domesticBooking?.requestId == id ? domesticJob : null;
        domesticBooking = booking;
        domesticTrade = booking.specialisationName ?? info.trade;
        domesticAddress = booking.address;
        domesticPinLatitude = booking.lat;
        domesticPinLongitude = booking.lng;
        if(previous == null) {
          settledCostRequestId = null;
          amountOwed = null;
          presenceCode = null;
          domesticJob = DomesticJob.searching;
        }
        if(booking.status == 'CANCELLED') {
          _markDomesticCancelled(id);
          domesticBooking = null;
          domesticJob = DomesticJob.idle;
          openRequestNotice = 'This request was cancelled.';
          return;
        }
        _receiveUserBooking(booking);
        if(previous == null && booking.receiptStatus == 'ACCEPTED' &&
            _savedDomesticStages[id] == DomesticJob.presence) {
          domesticJob = DomesticJob.presence;
        }
        _connectDomestic(id);
        if(currentScreen == EmergencyScreen.requests) {
          goTo(EmergencyScreen.domesticJob);
        }
      }
    } catch (_) {
      if(_canOpenRequest(generation)) {
        openRequestNotice = 'This request could not be loaded. Try again.';
      }
    } finally {
      if(!_disposed && generation == _sessionGeneration) {
        openingRequest = false;
        notifyListeners();
      }
    }
  }

  bool _canOpenRequest(int generation) =>
      !_disposed && generation == _sessionGeneration &&
      currentScreen == EmergencyScreen.requests;

  void _showSavedEmergency(EmergencyCall call) {
    _arrivalTimer?.cancel();
    clearRoute();
    hospitalName = null;
    hospitalAddress = null;
    callerMessage = null;
    hospitalError = null;
    resolvedAddress = call.pickupAddress;
    pinLatitude = call.pickupLatitude;
    pinLongitude = call.pickupLongitude;
    selectedDetail = call.emergencyDescription;
    peopleNeedingHelp = call.peopleCount;
    additionalDetails = call.additionalDetails;
    final restored = EmergencyRequestResult(
      requestId: call.requestId,
      status: call.status,
      assignedAmbulance: call.assignment,
      consideredNearest: null,
      pickupLatitude: call.pickupLatitude,
      pickupLongitude: call.pickupLongitude,
      updatedAt: call.updatedAt,
    );
    result = restored;
    requestId = call.requestId;
    outcome = createEmergencyOutcome(restored);
    rememberEmergencyRequest();
    _disconnectFromRequest();
    if(call.status == 'CANCELLED') {
      openRequestNotice = 'This request was cancelled.';
      return;
    }
    if(call.status == 'COMPLETED') {
      goTo(EmergencyScreen.emergencyComplete);
      return;
    }
    if(_hospitalLegStatuses.contains(call.status) && call.hospitalName != null &&
        call.hospitalAddress != null) {
      receivePickup(call);
    }
    else if(restored.assignedAmbulance != null) {
      currentScreen = EmergencyScreen.emergencyAssigned;
      beginCallerLeg(restored);
      _startArrivalSimulation();
    }
    else {
      currentScreen = EmergencyScreen.emergencyBusy;
    }
    _connectToRequest(call.requestId);
  }

  void _markDomesticCancelled(String id) {
    unawaited(_saveDomesticStage(id, null));
    domesticHistory.removeWhere((item) => item.id == id && item.status == 'Ongoing');
    unawaited(saveDomesticHistory());
  }

  void _receiveUserBooking(DomesticBooking booking, [String event = '']) {
    if(domesticBooking != null && booking.requestId != domesticBooking!.requestId) {
      return;
    }

    domesticBooking = booking;
    if(event == 'domestic.inspecting') {
      if(domesticJob == DomesticJob.assigned || domesticJob == DomesticJob.searching) {
        domesticJob = DomesticJob.enRoute;
        goTo(EmergencyScreen.domesticJob);
      }
      notifyListeners();
      return;
    }
    if(event == 'domestic.presence_started') {
      if(domesticJob == DomesticJob.inProgress) {
        presenceCode = null;
        domesticJob = DomesticJob.presence;
        unawaited(_saveDomesticStage(booking.requestId, domesticJob));
        goTo(EmergencyScreen.domesticJob);
      }
      notifyListeners();
      return;
    }
    if(event == 'domestic.work_finished') {
      unawaited(_saveDomesticStage(booking.requestId, null));
      presenceCode = null;
      domesticJob = DomesticJob.complete;
      goTo(EmergencyScreen.domesticJob);
      return;
    }
    if(booking.status == 'CANCELLED') {
      _markDomesticCancelled(booking.requestId);
      _emergencySocketService.disconnectDomestic();
      domesticBooking = null;
      domesticJob = DomesticJob.idle;
      goTo(EmergencyScreen.services);
      return;
    }
    if(booking.status == 'ACCEPTED' &&
        domesticJob == DomesticJob.searching &&
        booking.receiptStatus == null) {
      domesticJob = DomesticJob.assigned;
      startDomesticTrip(booking);
    }
    if(booking.finalTotal != null) {
      _settleUserCost(booking);
      return;
    }
    if(booking.receiptStatus == 'NEGOTIABLE' &&
        domesticJob != DomesticJob.costReview) {
      openCostReview(fromProvider: false);
      return;
    }
    notifyListeners();
  }

  void _settleUserCost(DomesticBooking booking) {
    if(settledCostRequestId == booking.requestId) {
      return;
    }

    settledCostRequestId = booking.requestId;
    final accepted = booking.receiptStatus == 'ACCEPTED';
    amountOwed = 'Amount owed: Rs. ${booking.finalTotal!.toStringAsFixed(0)}';
    final status = accepted ? 'Completed' : 'Inspection fee only';
    final index = domesticHistory.indexWhere(
      (item) => item.id.isNotEmpty && item.id == booking.requestId,
    );
    if(index >= 0) {
      final current = domesticHistory[index];
      domesticHistory[index] = (
        id: current.id,
        trade: current.trade,
        status: status,
        issue: current.issue,
        address: current.address,
        owed: amountOwed!,
        madeAt: current.madeAt,
      );
    }
    else {
      domesticHistory.add((
        id: booking.requestId,
        trade: domesticTrade,
        status: status,
        issue: domesticRequestText,
        address: domesticAddress.trim(),
        owed: amountOwed!,
        madeAt: DateTime.now(),
      ));
    }
    saveDomesticHistory();
    if(accepted) {
      domesticJob = DomesticJob.inProgress;
      if(_savedDomesticStages[booking.requestId] != DomesticJob.presence) {
        unawaited(_saveDomesticStage(booking.requestId, domesticJob));
      }
      goTo(EmergencyScreen.domesticJob);
      return;
    }
    domesticJob = DomesticJob.complete;
    unawaited(_saveDomesticStage(booking.requestId, null));
    goTo(EmergencyScreen.domesticJob);
  }

  Future<void> _cancelPendingBooking(String requestId) async {
    try {
      await _emergencyService.cancelDomesticRequest(requestId);
    }
    catch(_) {
      debugPrint('the server could not cancel that request');
    }
  }

  void cancelDomestic() {
    if (photoSubmission != null) {
      if (domesticSending) return;
      final key = _draftKey;
      final files = List.of(draftPhotos);
      _resetPhotoMemory();
      unawaited(_photoPrefs?.remove(key));
      for (final photo in files) {
        unawaited(jobPhotos.discard(photo).catchError((Object _) {}));
      }
    }
    final booking = domesticBooking;
    if(booking != null && booking.status == 'PENDING') {
      _cancelPendingBooking(booking.requestId);
      _markDomesticCancelled(booking.requestId);
    }
    _emergencySocketService.disconnectDomestic();
    domesticBooking = null;
    domesticJob = DomesticJob.idle;
    goTo(EmergencyScreen.services);
  }

  void cancelAssignedProvider() {
    _finishProviderJob();
    cancelDomestic();
  }

  void startProviderWork() {
    domesticJob = DomesticJob.inProgress;
    notifyListeners();
  }

  void openCostReview({required bool fromProvider}) {
    costFromProvider = fromProvider;
    costWaiting = false;
    amountOwed = null;
    domesticJob = DomesticJob.costReview;
    goTo(EmergencyScreen.costReview);
  }

  void backFromCostReview() {
    if(costFromProvider && activeJobId == null) {
      goTo(EmergencyScreen.providerDashboard);
      return;
    }
    domesticJob = DomesticJob.inProgress;
    goTo(
      costFromProvider ? EmergencyScreen.providerJob : EmergencyScreen.domesticJob,
    );
  }

  Future<void> submitRepairTotal(
    String typedTotal, {
    required List<({String name, double price})> components,
  }) async {
    final provider = providerProfile;
    final requestId = activeJobId;
    final total = double.tryParse(typedTotal.trim());
    if(costWaiting) {
      return;
    }
    if(provider == null || requestId == null) {
      showDomesticNotice('There is no active job to send a repair total for.');
      return;
    }
    if(total == null || total < 0) {
      showDomesticNotice('Type the repair total as a number.');
      return;
    }

    costWaiting = true;
    domesticNotice = null;
    notifyListeners();

    try {
      final submitted = await _emergencyService.submitRepairCost(
        providerId: provider.id,
        requestId: requestId,
        quotedTotal: total,
        components: components,
      );
      _receiveProviderBooking(submitted);
    } on ApiException catch (error) {
      costWaiting = false;
      showDomesticNotice(error.message);
    } on TimeoutException {
      costWaiting = false;
      showDomesticNotice('The server did not answer in time. Try again.');
    } catch (_) {
      costWaiting = false;
      showDomesticNotice('The repair total could not be sent. Try again.');
    }
  }

  Future<void> decideRepairTotal({required bool accept}) async {
    final requestId = domesticBooking?.requestId;
    if(requestId == null) {
      showDomesticNotice('There is no booking to decide on.');
      return;
    }

    try {
      final decided = await _emergencyService.decideRepairCost(
        requestId: requestId,
        accept: accept,
      );
      _receiveUserBooking(decided);
    } on ApiException catch (error) {
      showDomesticNotice(error.message);
    } on TimeoutException {
      showDomesticNotice('The server did not answer in time. Try again.');
    } catch (_) {
      showDomesticNotice('The decision could not be sent. Try again.');
    }
  }

  void finishDomestic(EmergencyScreen screen) {
    domesticJob = DomesticJob.idle;
    goTo(screen);
  }

  Future<bool> submitProviderRating(int stars) async {
    final providerId = chosenProvider?.id ?? domesticBooking?.providerId;
    if(providerId == null || stars < 1 || stars > 5) {
      showDomesticNotice('Choose a star from 1 to 5.');
      return false;
    }
    try {
      final saved = await _emergencyService.setProviderRating(
        providerId: providerId,
        rating: stars,
      );
      _applyProviderRating(providerId, saved);
      return true;
    } on ApiException catch (error) {
      showDomesticNotice(error.message);
    } on TimeoutException {
      showDomesticNotice('The rating took too long to save. Try again.');
    } catch (_) {
      showDomesticNotice('The rating could not be saved. Try again.');
    }
    return false;
  }

  void _applyProviderRating(String providerId, double rating) {
    if(chosenProvider?.id == providerId) {
      chosenProvider = chosenProvider!.withRating(rating);
    }
    if(providerProfile?.id == providerId) {
      providerProfile = providerProfile!.withRating(rating);
    }
    providers = [
      for(final row in providers)
        row.id == providerId ? row.withRating(rating) : row,
    ];
    notifyListeners();
  }

  void startProviderMode({required bool fromProfile, bool demo = false}) {
    providerFromProfile = fromProfile;
    providerDemo = demo;
    if(providerProfile == null && !demo) {
      if(otpFromRegistration && accountPath == AccountPath.provider) {
        providerTrade = registerTrade;
      }
      else {
        providerTrade = null;
      }
    }
    if(activeJobId == null) {
      providerDuty = ProviderDuty.available;
    }
    goTo(EmergencyScreen.providerDashboard);
    if(providerProfile == null) {
      loadProviders();
    }
    else {
      loadProviderJobs();
    }
  }

  void leaveProviderMode() {
    if(_sessionRole == AccountPath.provider) {
      return;
    }
    providerDemo = false;
    providerTrade = null;
    goTo(providerFromProfile ? EmergencyScreen.home : EmergencyScreen.login);
  }

  void setProviderOnline(bool online) {
    providerDuty = online ? ProviderDuty.available : ProviderDuty.offline;
    notifyListeners();
  }

  void chooseProviderProfile(ProviderRow provider) {
    providerProfile = provider;
    providerJobs = [];
    declinedJobIds.clear();
    activeJobId = null;
    providerDuty = ProviderDuty.available;
    final generation = _sessionGeneration;
    _emergencySocketService.connectProvider(
      providerId: provider.id,
      onBooking: (booking, [event = '']) {
        if(generation == _sessionGeneration && providerProfile?.id == provider.id) {
          _receiveProviderBooking(booking, event);
        }
      },
    );
    _providerNotifier?.start(onTap: openIncomingRequests);
    _restoreProviderJobs(provider.id);
  }

  void openIncomingRequests() {
    if(providerProfile == null) {
      return;
    }
    goTo(EmergencyScreen.providerIncoming);
  }

  Future<void> _readDeclinedJobs(String providerId) async {
    final prefs = await SharedPreferences.getInstance();
    if(_disposed || providerProfile?.id != providerId) {
      return;
    }
    final raw = prefs.getString(_declinedJobsKey);
    final decoded = raw == null ? null : jsonDecode(raw);
    declinedJobIds.clear();
    if(decoded is! Map) {
      return;
    }
    final saved = decoded[providerId];
    if(saved is! List) {
      return;
    }
    for(final id in saved) {
      if(id is String) {
        declinedJobIds.add(id);
      }
    }
  }

  Future<void> _writeDeclinedJobs(String providerId) async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_declinedJobsKey);
    final decoded = raw == null ? null : jsonDecode(raw);
    final stored = decoded is Map
        ? Map<String, dynamic>.from(decoded)
        : <String, dynamic>{};
    stored[providerId] = declinedJobIds.toList();
    await prefs.setString(_declinedJobsKey, jsonEncode(stored));
  }

  Future<void> _restoreProviderJobs(String providerId) async {
    await _readDeclinedJobs(providerId);
    if(!_disposed && providerProfile?.id == providerId) {
      await loadProviderJobs();
    }
  }

  Future<void> _saveProviderActiveJob(String? id) async {
    final providerId = providerProfile?.id;
    if(_sessionRole != AccountPath.provider || providerId == null) {
      return;
    }
    final prefs = await SharedPreferences.getInstance();
    final key = 'providerActiveJob:$providerId';
    if(id == null) {
      await prefs.remove(key);
    }
    else {
      await prefs.setString(key, id);
    }
  }

  void signOutProvider() {
    if(_sessionRole == AccountPath.provider) {
      unawaited(_forgetSession());
    }
    _emergencySocketService.disconnectProvider();
    providerProfile = null;
    providerJobs = [];
    activeJobId = null;
    openedJobId = null;
    finishedJobId = null;
    declinedJobIds.clear();
    providerPaidText = null;
    providerPaidBy = null;
    amountOwed = null;
    presenceNotice = null;
    presenceChecking = false;
    costWaiting = false;
    providerJobsLoading = false;
    clearRoute();
    pendingProviderCnic = '';
    pendingProviderName = '';
    pendingProviderPhone = '';
    pendingProviderAddressLine1 = '';
    pendingProviderAddressLine2 = '';
    providerDuty = ProviderDuty.available;
    providerDemo = false;
    providerTrade = null;
    matchedProvider = null;
    goTo(EmergencyScreen.login);
  }

  Future<void> loadProviderJobs() async {
    final provider = providerProfile;
    if(provider == null || providerJobsLoading) {
      return;
    }
    final generation = _sessionGeneration;
    bool isCurrent() => !_disposed && generation == _sessionGeneration &&
        providerProfile?.id == provider.id;

    providerJobsLoading = true;
    notifyListeners();

    try {
      final jobs = await _emergencyService.listProviderRequests(provider.id);
      if(!isCurrent()) {
        return;
      }
      providerJobs = jobs;
      if(_sessionRole == AccountPath.provider && activeJobId == null) {
        final prefs = await SharedPreferences.getInstance();
        if(!isCurrent()) {
          return;
        }
        final saved = _jobById(prefs.getString('providerActiveJob:${provider.id}'));
        if(saved != null && saved.status == 'ACCEPTED' &&
            saved.receiptStatus != 'DECLINED' && saved.finishedAt == null) {
          activeJobId = saved.requestId;
          providerDuty = ProviderDuty.onJob;
        }
      }
      final rows = await _emergencyService.listProviders();
      if(!isCurrent()) {
        return;
      }
      for(final row in rows) {
        if(row.id == provider.id) {
          providerProfile = provider.withRating(row.rating);
          break;
        }
      }
    } on ApiException catch (error) {
      if(isCurrent()) domesticNotice = error.message;
    } on TimeoutException {
      if(isCurrent()) domesticNotice = 'The job list took too long to load. Try again.';
    } catch (_) {
      if(isCurrent()) domesticNotice = 'The job list could not be loaded. Try again.';
    } finally {
      if(isCurrent()) {
        providerJobsLoading = false;
        notifyListeners();
      }
    }
  }

  void _rememberProviderPayment(DomesticBooking booking) {
    amountOwed = 'Amount owed: Rs. ${booking.finalTotal!.toStringAsFixed(0)}';
    providerPaidText =
        'You were paid Rs. ${booking.finalTotal!.toStringAsFixed(0)}';
    final paidBy = booking.userName?.trim();
    providerPaidBy = paidBy == null || paidBy.isEmpty ? null : paidBy;
  }

  void confirmProviderArrival() {
    clearRoute();
    openCostReview(fromProvider: true);
    final requestId = activeJobId;
    if(requestId != null) {
      _emergencySocketService.relayDomestic('domestic.inspecting', requestId);
    }
  }

  void finishProviderWork() {
    final job = activeJob;
    if(job == null || job.finalTotal == null) {
      return;
    }
    presenceNotice = null;
    goTo(EmergencyScreen.providerScan);
    _emergencySocketService.relayDomestic('domestic.presence_started', job.requestId);
  }

  void leaveProviderScan() {
    presenceNotice = null;
    goTo(EmergencyScreen.providerJob);
  }

  void showPresenceNotice(String message) {
    presenceNotice = message;
    notifyListeners();
  }

  Future<void> submitPresenceScan(String code) async {
    final job = activeJob;
    if(job == null || presenceChecking) {
      return;
    }
    presenceChecking = true;
    presenceNotice = null;
    notifyListeners();
    try {
      final position = await _positionReader();
      final booking = await _emergencyService.presenceScan(
        requestId: job.requestId,
        code: code,
        lat: position?.lat,
        lng: position?.lng,
      );
      if(currentScreen == EmergencyScreen.providerScan) {
        _rememberProviderPayment(booking.finalTotal == null ? job : booking);
        _finishProviderJob();
        goTo(EmergencyScreen.providerPaid);
      }
    } catch (_) {
      presenceNotice = 'The scan did not count. Try again.';
    } finally {
      presenceChecking = false;
      notifyListeners();
    }
  }

  Future<void> refreshPresenceCode() async {
    final booking = domesticBooking;
    if(booking == null || domesticJob != DomesticJob.presence) {
      return;
    }
    try {
      final position = await _positionReader();
      final code = await _emergencyService.presenceCode(
        requestId: booking.requestId,
        lat: position?.lat,
        lng: position?.lng,
      );
      if(domesticJob == DomesticJob.presence) {
        presenceCode = code;
        notifyListeners();
      }
    } catch (_) {
      debugPrint('the scan code could not be refreshed this time');
    }
  }

  void leavePresence() {
    presenceCode = null;
    domesticJob = DomesticJob.inProgress;
    goTo(EmergencyScreen.domesticJob);
  }

  static Future<({double lat, double lng})?> _readPhonePosition() async {
    try {
      if(!await Geolocator.isLocationServiceEnabled()) {
        return null;
      }
      var permission = await Geolocator.checkPermission();
      if(permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
      }
      if(permission == LocationPermission.denied ||
          permission == LocationPermission.deniedForever) {
        return null;
      }
      final position = await Geolocator.getCurrentPosition().timeout(
        const Duration(seconds: 4),
      );
      return (lat: position.latitude, lng: position.longitude);
    } catch (_) {
      return null;
    }
  }

  void _receiveProviderBooking(DomesticBooking booking, [String event = '']) {
    final index = providerJobs.indexWhere(
      (job) => job.requestId == booking.requestId,
    );
    if(index >= 0) {
      providerJobs[index] = booking;
    }
    else {
      providerJobs.insert(0, booking);
      if(booking.status == 'PENDING' &&
          !declinedJobIds.contains(booking.requestId) &&
          currentScreen != EmergencyScreen.providerIncoming) {
        _providerNotifier?.showNewJobs();
      }
    }
    if(booking.requestId == activeJobId &&
        booking.quotedTotal != null &&
        booking.finalTotal == null) {
      costWaiting = false;
    }
    if(event == 'domestic.inspecting' || event == 'domestic.presence_started') {
      notifyListeners();
      return;
    }
    if(event == 'domestic.work_finished') {
      if(currentScreen != EmergencyScreen.providerPaid && booking.finalTotal != null) {
        _rememberProviderPayment(booking);
        _finishProviderJob();
        goTo(EmergencyScreen.providerPaid);
      }
      notifyListeners();
      return;
    }
    if(booking.finalTotal != null && booking.requestId == activeJobId) {
      costWaiting = false;
      _rememberProviderPayment(booking);
      if(booking.receiptStatus == 'DECLINED') {
        _finishProviderJob();
        goTo(EmergencyScreen.providerPaid);
      }
      else if(booking.receiptStatus == 'ACCEPTED' &&
          currentScreen != EmergencyScreen.providerJob &&
          currentScreen != EmergencyScreen.providerScan &&
          currentScreen != EmergencyScreen.providerPaid) {
        goTo(EmergencyScreen.providerAccepted);
      }
    }
    notifyListeners();
  }

  Future<void> saveInspectionFee(String typedFee) async {
    final provider = providerProfile;
    final fee = double.tryParse(typedFee.trim());
    if(provider == null) {
      return;
    }
    if(fee == null || fee < 0) {
      showDomesticNotice('Type the inspection fee as a number.');
      return;
    }

    try {
      final saved = await _emergencyService.setInspectionFee(
        providerId: provider.id,
        inspectionFee: fee,
      );
      providerProfile = provider.withFee(saved);
      providers = [
        for(final row in providers) row.id == provider.id ? row.withFee(saved) : row,
      ];
      domesticNotice = 'Inspection fee saved: Rs. ${saved.toStringAsFixed(0)}.';
    } on ApiException catch (error) {
      domesticNotice = error.message;
    } on TimeoutException {
      domesticNotice = 'The fee took too long to save. Try again.';
    } catch (_) {
      domesticNotice = 'The inspection fee could not be saved. Try again.';
    }
    notifyListeners();
  }

  List<DomesticBooking> get incomingJobs {
    return providerJobs
        .where(
          (job) => job.status == 'PENDING' && !declinedJobIds.contains(job.requestId),
        )
        .toList();
  }

  List<DomesticBooking> get acceptedJobs {
    return providerJobs.where((job) => job.status == 'ACCEPTED').toList();
  }

  DomesticBooking? _jobById(String? requestId) {
    for(final job in providerJobs) {
      if(job.requestId == requestId) {
        return job;
      }
    }
    return null;
  }

  DomesticBooking? get openedJob => _jobById(openedJobId);

  DomesticBooking? get activeJob => _jobById(activeJobId);

  DomesticBooking? get finishedJob => _jobById(finishedJobId);

  void openJob(String requestId) {
    openedJobId = requestId;
    goTo(EmergencyScreen.providerRequest);
  }

  void openFinishedJob(String requestId) {
    finishedJobId = requestId;
    goTo(EmergencyScreen.providerJob);
  }

  void closeFinishedJob() {
    finishedJobId = null;
    goTo(EmergencyScreen.providerDashboard);
  }

  void openActiveJob(String requestId) {
    finishedJobId = null;
    activeJobId = requestId;
    providerDuty = ProviderDuty.onJob;
    goTo(EmergencyScreen.providerJob);
  }

  void declineJob() {
    _declineRequest(openedJobId);
    goTo(EmergencyScreen.providerDashboard);
  }

  void declineIncomingJob(String requestId) {
    _declineRequest(requestId);
    notifyListeners();
  }

  void _declineRequest(String? requestId) {
    final providerId = providerProfile?.id;
    if(requestId == null) {
      return;
    }
    declinedJobIds.add(requestId);
    if(providerId != null) {
      _writeDeclinedJobs(providerId);
    }
    _cancelPendingBooking(requestId);
  }

  void acceptIncomingJob(String requestId) {
    openedJobId = requestId;
    acceptJob();
  }

  Future<void> acceptJob() async {
    final provider = providerProfile;
    final requestId = openedJobId;
    if(provider == null || requestId == null) {
      showDomesticNotice('There is no job open to accept.');
      return;
    }

    try {
      final accepted = await _emergencyService.acceptProviderRequest(
        providerId: provider.id,
        requestId: requestId,
      );
      _receiveProviderBooking(accepted);
      finishedJobId = null;
      if(domesticBooking?.requestId == accepted.requestId) {
        domesticBooking = accepted;
      }
      activeJobId = accepted.requestId;
      unawaited(_saveProviderActiveJob(activeJobId));
      providerDuty = ProviderDuty.onJob;
      startDomesticTrip(accepted);
      goTo(EmergencyScreen.providerEnRoute);
    } on ApiException catch (error) {
      showDomesticNotice(error.message);
    } on TimeoutException {
      showDomesticNotice('The server did not answer in time. Try again.');
    } catch (_) {
      showDomesticNotice('The job could not be accepted. Try again.');
    }
  }

  void _finishProviderJob() {
    if(activeJobId == null) {
      return;
    }

    activeJobId = null;
    unawaited(_saveProviderActiveJob(null));
    providerDuty = ProviderDuty.available;
  }

  void openDriverPortal() {
    if(driverId == null) {
      goTo(EmergencyScreen.home);
      return;
    }
    goTo(EmergencyScreen.driverJob);
    loadDriverPortal();
  }

  Future<void> loadDriverAmbulances() async {
    driverLoading = true;
    driverError = null;
    notifyListeners();

    try {
      driverAmbulances = await _emergencyService.listAmbulances();
    } on ApiException catch (error) {
      driverError = error.message;
    } on TimeoutException {
      driverError = 'The ambulance list took too long to load. Try again.';
    } catch (_) {
      driverError = 'The ambulance list could not be loaded. Try again.';
    } finally {
      driverLoading = false;
      notifyListeners();
    }
  }

  void chooseDriverAmbulance(AmbulanceRow ambulance) {
    final id = ambulance.driverId;
    if(id == null) {
      driverError = '${ambulance.label} has no driver on record.';
      notifyListeners();
      return;
    }

    driverId = id;
    driverAmbulanceLabel = ambulance.label;
    driverAmbulanceStatus = ambulance.status;
    driverAmbulanceLat = ambulance.latitude;
    driverAmbulanceLng = ambulance.longitude;
    driverCall = null;
    driverOffer = null;
    driverOfferNotice = null;
    clearRoute();
    _connectDriver(id);
  }

  void _connectDriver(String id) {
    _emergencySocketService.connectDriver(
      driverId: id,
      onCall: _receiveDriverCall,
      onAmbulance: _receiveAmbulanceStatus,
      onOffer: _receiveDriverOffer,
      onTaken: _receiveOfferTaken,
    );
    loadDriverPortal();
  }

  void signOutDriver() {
    if(_sessionRole == AccountPath.driver) {
      unawaited(_forgetSession());
    }
    _emergencySocketService.disconnectDriver();
    driverId = null;
    driverAmbulanceLabel = null;
    driverAmbulanceStatus = null;
    driverAmbulanceLat = null;
    driverAmbulanceLng = null;
    driverCall = null;
    driverOffer = null;
    driverOfferNotice = null;
    driverLoading = false;
    driverError = null;
    matchedDriver = null;
    clearRoute();
    goTo(EmergencyScreen.login);
  }

  Future<void> markDriverUnavailable() {
    return _setDriverAvailability(available: false);
  }

  Future<void> markDriverAvailable() {
    return _setDriverAvailability(available: true);
  }

  Future<void> _setDriverAvailability({required bool available}) async {
    final id = driverId;
    final requiredStatus = available ? 'UNAVAILABLE' : 'FREE';
    if(id == null || driverCall != null || driverAmbulanceStatus != requiredStatus || driverLoading) {
      return;
    }

    driverLoading = true;
    driverError = null;
    notifyListeners();
    try {
      driverAmbulanceStatus = await _emergencyService.setDriverAvailability(
        driverId: id,
        available: available,
      );
    } on ApiException catch (error) {
      driverError = error.message;
    } on TimeoutException {
      driverError = 'The server did not answer in time. Try again.';
    } catch (_) {
      driverError = available
          ? 'The ambulance could not be marked available. Try again.'
          : 'The ambulance could not be marked unavailable. Try again.';
    } finally {
      driverLoading = false;
      notifyListeners();
    }
  }

  Future<void> loadDriverPortal() async {
    final id = driverId;
    if(id == null) {
      return;
    }
    final generation = _sessionGeneration;
    bool isCurrent() =>
        !_disposed && generation == _sessionGeneration && driverId == id;

    driverLoading = true;
    driverError = null;
    notifyListeners();

    try {
      final portal = await _emergencyService.loadDriverPortal(id);
      if(!isCurrent()) {
        return;
      }
      driverAmbulanceLabel = portal.ambulanceLabel ?? driverAmbulanceLabel;
      final call = portal.activeRequest;
      final openCall = call == null || _closedCallStatuses.contains(call.status)
          ? null
          : call;
      final portalStatus = portal.ambulanceStatus;
      final keepLocalFree = openCall == null
          && driverAmbulanceStatus == 'FREE'
          && portalStatus == 'UNAVAILABLE';
      if(!keepLocalFree) {
        driverAmbulanceStatus = portalStatus;
      }
      driverCall = openCall;
      syncDriverRoute();
    } on ApiException catch (error) {
      if(isCurrent()) driverError = error.message;
    } on TimeoutException {
      if(isCurrent()) driverError = 'The driver portal took too long to load. Try again.';
    } catch (_) {
      if(isCurrent()) driverError = 'The driver portal could not be loaded. Try again.';
    } finally {
      if(isCurrent()) {
        driverLoading = false;
        notifyListeners();
      }
    }
  }

  void _receiveAmbulanceStatus(String ambulanceId, String status) {
    if(driverId == null || driverAmbulanceStatus == status) {
      return;
    }
    driverAmbulanceStatus = status;
    notifyListeners();
  }

  void _receiveDriverOffer(EmergencyCall offer) {
    if(driverId == null || driverCall != null) {
      return;
    }
    driverOffer = offer;
    driverOfferNotice = null;
    _loadOfferRoute(offer);
    notifyListeners();
  }

  Future<void> _loadOfferRoute(EmergencyCall offer) async {
    driverOfferKm = null;
    driverOfferMinutes = null;
    driverOfferRouteLoading = false;
    final fromLat = driverAmbulanceLat;
    final fromLng = driverAmbulanceLng;
    final toLat = offer.pickupLatitude;
    final toLng = offer.pickupLongitude;
    if(fromLat == null || fromLng == null || toLat == null || toLng == null) {
      return;
    }
    final straightKm = straightLineKm(fromLat, fromLng, toLat, toLng);
    if(Platform.environment['FLUTTER_TEST'] == 'true') {
      driverOfferKm = straightKm;
      return;
    }

    driverOfferRouteLoading = true;
    ({double km, int minutes})? estimate;
    try {
      final response = await http
          .get(Uri.parse(
            'https://router.project-osrm.org/route/v1/driving/$fromLng,$fromLat;$toLng,$toLat?overview=full&geometries=geojson',
          ))
          .timeout(const Duration(seconds: 5));
      if(response.statusCode == 200) {
        estimate = parseRoadEstimate(response.body);
      }
    } catch (error) {
      debugPrint('could not get a road route for this offer, so the card shows the straight-line distance: $error');
    }
    if(!identical(driverOffer, offer)) {
      return;
    }
    driverOfferKm = estimate?.km ?? straightKm;
    driverOfferMinutes = estimate?.minutes;
    driverOfferRouteLoading = false;
    notifyListeners();
  }

  void _receiveOfferTaken(String requestId) {
    if(driverOffer?.requestId != requestId) {
      return;
    }
    driverOffer = null;
    driverOfferNotice = 'The call was taken.';
    notifyListeners();
  }

  Future<void> acceptDriverOffer() async {
    final id = driverId;
    final offer = driverOffer;
    if(id == null || offer == null || driverLoading) {
      return;
    }

    driverLoading = true;
    driverError = null;
    notifyListeners();
    try {
      driverCall = await _emergencyService.updateDriverRequest(
        driverId: id,
        requestId: offer.requestId,
        action: 'accept',
      );
      driverOffer = null;
      driverAmbulanceStatus = 'BUSY';
      syncDriverRoute();
    } on ApiException catch (error) {
      if(error.statusCode == 409) {
        driverOffer = null;
        driverOfferNotice = 'The call was taken.';
      }
      else {
        driverError = error.message;
      }
    } on TimeoutException {
      driverError = 'The server did not answer in time. Try again.';
    } catch (_) {
      driverError = 'The call could not be accepted. Try again.';
    } finally {
      driverLoading = false;
      notifyListeners();
    }
  }

  Future<void> declineDriverOffer() async {
    final id = driverId;
    final offer = driverOffer;
    if(id == null || offer == null) {
      return;
    }

    driverOffer = null;
    notifyListeners();
    try {
      await _emergencyService.declineDriverRequest(
        driverId: id,
        requestId: offer.requestId,
      );
    } catch (_) {
      // A decline that does not arrive lapses on the server when the offer times out.
    }
  }

  void _receiveDriverCall(EmergencyCall call) {
    final forThisDriver = call.assignedDriverId == driverId;
    if(forThisDriver && !_closedCallStatuses.contains(call.status)) {
      driverCall = call;
      driverOffer = null;
      driverOfferNotice = null;
      driverAmbulanceStatus = 'BUSY';
      syncDriverRoute();
    }
    else if(driverCall?.requestId == call.requestId) {
      driverCall = null;
      clearRoute();
      if(call.status == 'COMPLETED') {
        driverAmbulanceStatus = 'FREE';
      }
    }
    notifyListeners();
  }

  Future<bool> sendDriverUpdate(String action) async {
    final id = driverId;
    final call = driverCall;
    if(id == null || call == null) {
      driverError = 'There is no active call to update.';
      notifyListeners();
      return false;
    }

    driverLoading = true;
    driverError = null;
    notifyListeners();

    try {
      final updated = await _emergencyService.updateDriverRequest(
        driverId: id,
        requestId: call.requestId,
        action: action,
      );
      if(_closedCallStatuses.contains(updated.status)) {
        driverCall = null;
        driverAmbulanceStatus = 'FREE';
        clearRoute();
      }
      else {
        driverCall = updated;
        syncDriverRoute();
      }
      return true;
    } on ApiException catch (error) {
      driverError = error.message;
    } on TimeoutException {
      driverError = 'The server did not answer in time. Try again.';
    } catch (_) {
      driverError = 'The $action update could not be sent. Try again.';
    } finally {
      driverLoading = false;
      notifyListeners();
    }
    return false;
  }

  Future<bool> reassignDriverRequest() async {
    final id = driverId;
    final call = driverCall;
    if(id == null || call == null || driverLoading) {
      return false;
    }

    driverLoading = true;
    driverError = null;
    notifyListeners();

    try {
      final reassigned = await _emergencyService.reassignDriverRequest(
        driverId: id,
        requestId: call.requestId,
        lat: driverAmbulanceLat,
        lng: driverAmbulanceLng,
      );
      driverAmbulanceStatus = reassigned.status;
      driverCall = null;
      clearRoute();
      return true;
    } on ApiException catch (error) {
      if(error.statusCode == 404) {
        driverError =
            'This call is no longer assigned to your ambulance. Tap Refresh to see your current call.';
      }
      else if(error.statusCode == 409) {
        driverError =
            'This call can no longer be handed over. Tap Refresh to see its current status.';
      }
      else {
        driverError = error.message;
      }
    } on TimeoutException {
      driverError = 'The server did not answer in time. Try again.';
    } catch (_) {
      driverError = 'The ambulance could not be marked unavailable. Try again.';
    } finally {
      driverLoading = false;
      notifyListeners();
    }
    return false;
  }

  void selectDetail(String detail) {
    selectedDetail = detail;
    notifyListeners();
  }

  void selectPeopleNeedingHelp(int count) {
    peopleNeedingHelp = count;
    notifyListeners();
  }

  void setAdditionalDetails(String value) {
    additionalDetails = value;
  }

  void setEmergencyPin({
    required double latitude,
    required double longitude,
    required String address,
  }) {
    pinLatitude = latitude;
    pinLongitude = longitude;
    resolvedAddress = address;
    notifyListeners();
  }

  void setTestAmbulanceRequest({
    required double latitude,
    required double longitude,
    required String address,
    required String incident,
    required int people,
  }) {
    pinLatitude = latitude;
    pinLongitude = longitude;
    resolvedAddress = address;
    selectedDetail = incident;
    peopleNeedingHelp = people;
    additionalDetails = null;
    detailsFromSpeech = false;
    detailsNotice = null;
    notifyListeners();
  }

  String? takeDetailsNotice() {
    final notice = detailsNotice;
    detailsNotice = null;
    return notice;
  }

  void typeDetailsInstead() {
    selectedDetail = null;
    peopleNeedingHelp = null;
    additionalDetails = null;
    detailsFromSpeech = false;
    detailsNotice = 'Fill in what happened and how many people need help.';
    currentScreen = EmergencyScreen.emergencyDetails;
    notifyListeners();
  }

  String get homeTitle => homeAddress ?? defaultHomeTitle;

  bool get isCaller =>
      signedInUserId != null &&
      accountPath != AccountPath.driver &&
      accountPath != AccountPath.provider;

  void _radioChanged(bool up) {
    radioUp = up;
    if(!up && offlineStage == OfflineStage.none && isCaller) {
      _startReconnecting();
      return;
    }
    if(up && offlineStage == OfflineStage.reconnecting) {
      _offlineTimer?.cancel();
      offlineStage = OfflineStage.none;
      notifyListeners();
    }
  }

  void _startReconnecting() {
    _offlineTimer?.cancel();
    offlineStage = OfflineStage.reconnecting;
    notifyListeners();
    _offlineTimer = Timer(reconnectWait, () {
      offlineStage = OfflineStage.notice;
      notifyListeners();
      _offlineTimer = Timer(offlineNoticeTime, () {
        offlineStage = OfflineStage.offline;
        notifyListeners();
      });
    });
  }

  void retryConnection() {
    if(offlineStage != OfflineStage.offline) {
      return;
    }
    if(radioUp) {
      offlineStage = OfflineStage.none;
      notifyListeners();
      return;
    }
    _startReconnecting();
  }

  Future<void> loadSavedHospitals() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_savedHospitalsKey);
    final decoded = raw == null ? null : jsonDecode(raw);
    if(decoded is! List) {
      return;
    }
    savedHospitals = [
      for(final item in decoded)
        if(item is Map && item['id'] != null && item['name'] is String)
          HospitalRow.fromJson(Map<String, dynamic>.from(item)),
    ];
    notifyListeners();
  }

  Future<void> refreshSavedHospitals() async {
    if(!radioUp || !isCaller) {
      return;
    }
    final List<HospitalRow> rows;
    try {
      rows = await _emergencyService.listHospitals();
    } catch (_) {
      return;
    }
    savedHospitals = rows;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _savedHospitalsKey,
      jsonEncode([for(final row in rows) row.toJson()]),
    );
  }

  void setOfflinePin(double latitude, double longitude) {
    offlinePinLatitude = latitude;
    offlinePinLongitude = longitude;
    notifyListeners();
  }

  List<({HospitalRow hospital, double km})> nearestSavedHospitals() {
    final latitude = offlinePinLatitude;
    final longitude = offlinePinLongitude;
    if(latitude == null || longitude == null) {
      return const [];
    }
    const distance = Distance();
    final pin = LatLng(latitude, longitude);
    final rows = [
      for(final hospital in savedHospitals)
        if(hospital.latitude != null && hospital.longitude != null)
          (
            hospital: hospital,
            km: distance.distance(
                  pin,
                  LatLng(hospital.latitude!, hospital.longitude!),
                ) /
                1000,
          ),
    ];
    rows.sort((a, b) => a.km.compareTo(b.km));
    return rows;
  }

  Future<void> loadHomePlaces() async {
    final owner = _sessionRole == AccountPath.user ? signedInUserId : null;
    if(owner == null) {
      return;
    }
    final prefs = await SharedPreferences.getInstance();
    if(_disposed || signedInUserId != owner || _sessionRole != AccountPath.user) {
      return;
    }
    providerSort = switch(prefs.get('$_providerSortKey:$owner')) {
      'rating:asc' => (by: ProviderSortBy.rating, ascending: true),
      'rating:desc' => (by: ProviderSortBy.rating, ascending: false),
      'distance:asc' => (by: ProviderSortBy.distance, ascending: true),
      'distance:desc' => (by: ProviderSortBy.distance, ascending: false),
      _ => null,
    };
    final raw = prefs.getString('$_homePlacesKey:$owner');
    final decoded = raw == null ? null : jsonDecode(raw);
    homePlaces.clear();
    homeAddress = null;
    homeLatitude = null;
    homeLongitude = null;
    if(decoded is List) {
      for(final item in decoded) {
        if(item is Map &&
            item['address'] is String &&
            item['latitude'] is num &&
            item['longitude'] is num) {
          homePlaces.add((
            address: item['address'] as String,
            latitude: (item['latitude'] as num).toDouble(),
            longitude: (item['longitude'] as num).toDouble(),
          ));
        }
      }
    }
    final chosen = prefs.getString('$_homeChosenKey:$owner');
    for(final place in homePlaces) {
      if(place.address == chosen) {
        homeAddress = place.address;
        homeLatitude = place.latitude;
        homeLongitude = place.longitude;
      }
    }
    _refreshProviderDistances();
    notifyListeners();
  }

  Future<void> saveHomePlace({
    required String address,
    required double latitude,
    required double longitude,
  }) async {
    homePlaces.removeWhere((place) => place.address == address);
    homePlaces.insert(0, (
      address: address,
      latitude: latitude,
      longitude: longitude,
    ));
    homeAddress = address;
    homeLatitude = latitude;
    homeLongitude = longitude;
    _refreshProviderDistances();
    notifyListeners();
    final owner = _sessionRole == AccountPath.user ? signedInUserId : null;
    if(owner == null) {
      return;
    }
    final places = jsonEncode([
      for(final place in homePlaces)
        {
          'address': place.address,
          'latitude': place.latitude,
          'longitude': place.longitude,
        },
    ]);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('$_homePlacesKey:$owner', places);
    await prefs.setString('$_homeChosenKey:$owner', address);
  }

  Future<void> selectHomePlace(
    ({String address, double latitude, double longitude}) place,
  ) async {
    homeAddress = place.address;
    homeLatitude = place.latitude;
    homeLongitude = place.longitude;
    _refreshProviderDistances();
    notifyListeners();
    final owner = _sessionRole == AccountPath.user ? signedInUserId : null;
    if(owner == null) {
      return;
    }
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('$_homeChosenKey:$owner', place.address);
  }

  Future<({double latitude, double longitude, String address})?>
  locateDevice() async {
    locationProblem = null;
    final serviceEnabled = await Geolocator.isLocationServiceEnabled();
    if(!serviceEnabled) {
      locationProblem = 'Location is turned off. Type the address instead.';
      return null;
    }

    var permission = await Geolocator.checkPermission();
    if(permission == LocationPermission.denied) {
      permission = await Geolocator.requestPermission();
    }
    if(permission == LocationPermission.denied ||
        permission == LocationPermission.deniedForever) {
      locationProblem = 'Location permission is off. Type the address instead.';
      return null;
    }

    final Position position;
    try {
      position = await Geolocator.getCurrentPosition().timeout(
        const Duration(seconds: 15),
      );
    } on TimeoutException {
      locationProblem = 'Your location took too long to find. Type the address instead.';
      return null;
    }
    final address = await labelForCoordinates(
      position.latitude,
      position.longitude,
    );
    return (
      latitude: position.latitude,
      longitude: position.longitude,
      address: address,
    );
  }

  Future<({double latitude, double longitude, String address})?> lookupAddress(
    String query,
  ) async {
    final trimmed = query.trim();
    if(trimmed.isEmpty) {
      return null;
    }

    final response = await http
        .get(
          Uri.https('nominatim.openstreetmap.org', '/search', {
            'format': 'jsonv2',
            'limit': '1',
            'q': trimmed,
          }),
          headers: {'User-Agent': _mapServiceAgent},
        )
        .timeout(const Duration(seconds: 20));
    if(response.statusCode != 200) {
      throw Exception('The address lookup did not finish.');
    }

    final decoded = jsonDecode(response.body);
    if(decoded is! List || decoded.isEmpty || decoded.first is! Map) {
      return null;
    }

    final place = decoded.first as Map;
    final latitude = double.tryParse('${place['lat']}');
    final longitude = double.tryParse('${place['lon']}');
    if(latitude == null || longitude == null) {
      return null;
    }

    final name = place['display_name'];
    return (
      latitude: latitude,
      longitude: longitude,
      address: name is String && name.isNotEmpty ? name : trimmed,
    );
  }

  Future<String> labelForCoordinates(double latitude, double longitude) async {
    try {
      final response = await http
          .get(
            Uri.https('nominatim.openstreetmap.org', '/reverse', {
              'format': 'jsonv2',
              'lat': '$latitude',
              'lon': '$longitude',
            }),
            headers: {'User-Agent': _mapServiceAgent},
          )
          .timeout(const Duration(seconds: 20));
      if(response.statusCode != 200) {
        return 'Current location';
      }

      final decoded = jsonDecode(response.body);
      if(decoded is Map &&
          decoded['display_name'] is String &&
          (decoded['display_name'] as String).isNotEmpty) {
        return decoded['display_name'] as String;
      }
    } catch (_) {
      return 'Current location';
    }

    return 'Current location';
  }

  Future<void> submitSpeech(List<int> bytes) async {
    if(geminiApiKey.isEmpty) {
      typeDetailsInstead();
      return;
    }

    try {
      final transcript = await _transcribeClip(bytes);
      if(transcript == null || transcript.trim().isEmpty) {
        typeDetailsInstead();
        return;
      }

      var parsed = _readSpeechJson(transcript);
      if(parsed == null) {
        final mapped = await _geminiText(geminiTextModel, [
          {
            'text':
                'Return JSON only with keys incident, people, and details. '
                'incident is Cardiac, Accident, Injury, Medical, or null. '
                'people is 1, 2, 3, 4, or null. Use 4 when four or more people need help. '
                'details is a short extra note or null. Speech: $transcript',
          },
        ]);
        if(mapped != null) {
          parsed = _readSpeechJson(mapped);
        }
      }
      if(parsed == null) {
        typeDetailsInstead();
        return;
      }

      final incident = _allowedIncident(parsed['incident']);
      final people = _allowedPeople(parsed['people']);
      final details = _allowedDetails(parsed['details']);
      selectedDetail = incident;
      peopleNeedingHelp = people;
      additionalDetails = incident == null && people == null ? null : details;
      detailsFromSpeech = incident != null || people != null;
      detailsNotice = _noticeFor(incident, people);
      currentScreen = EmergencyScreen.emergencyDetails;
      notifyListeners();
    } catch (_) {
      typeDetailsInstead();
    }
  }

  Future<void> requestAmbulance() async {
    if(isRequesting) {
      return;
    }

    final latitude = pinLatitude;
    final longitude = pinLongitude;
    final address = resolvedAddress;
    if(latitude == null || longitude == null || address == null) {
      errorMessage = 'Set a location before requesting an ambulance.';
      notifyListeners();
      return;
    }
    final description = selectedDetail;
    final peopleCount = peopleNeedingHelp;
    if(description == null || peopleCount == null) {
      errorMessage = 'Choose what happened and how many people need help.';
      notifyListeners();
      return;
    }

    _arrivalTimer?.cancel();
    _arrivalTimer = null;
    hospitalName = null;
    hospitalAddress = null;
    hospitalError = null;
    callerMessage = null;
    isRequesting = true;
    errorMessage = null;
    currentScreen = EmergencyScreen.emergencySearch;
    notifyListeners();

    try {
      result = await _emergencyService.createEmergencyRequest(
        lat: latitude,
        lng: longitude,
        address: address,
        description: description,
        peopleCount: peopleCount,
        inputMethod: detailsFromSpeech ? 'VOICE' : 'MANUAL',
        additionalDetails: additionalDetails,
        callerPhone: signedInUserPhone,
        callerName: signedInUserName,
      );
      updateRequest(
        requestId: result!.requestId,
        outcome: createEmergencyOutcome(result!),
      );

      rememberEmergencyRequest();
      if(result!.status == 'QUEUED' && result!.searching) {
        _connectToRequest(result!.requestId);
      }
      else if(result!.status == 'QUEUED') {
        currentScreen = EmergencyScreen.emergencyBusy;
      }
      else {
        currentScreen = EmergencyScreen.emergencyAssigned;
        beginCallerLeg(result!);
        _connectToRequest(result!.requestId);
        _startArrivalSimulation();
      }
    } on TimeoutException {
        currentScreen = EmergencyScreen.emergencyConfirm;
        errorMessage =
            'The server was asleep and is waking up now, so tap request again.';
      } on ApiException catch (error) {
        currentScreen = EmergencyScreen.emergencyConfirm;
        errorMessage = error.message;
      } catch (_) {
        currentScreen = EmergencyScreen.emergencyConfirm;
        errorMessage =
            'We could not send the emergency request. Please try again.'; 

    } finally {
      isRequesting = false;
      notifyListeners();
    }
  }

  Future<void> retryCompletion() {
    return _completeEmergencyRequest();
  }

  void rememberEmergencyRequest() {
    final sent = result;
    if(sent == null) {
      return;
    }
    final index = emergencyRequests.indexWhere((item) => item.id == sent.requestId);
    final typed = additionalDetails?.trim() ?? '';
    final entry = (
      id: sent.requestId,
      address: resolvedAddress,
      happened: selectedDetail,
      people: peopleNeedingHelp,
      status: sent.status,
      madeAt: index >= 0 ? emergencyRequests[index].madeAt : DateTime.now(),
      details: typed.isNotEmpty
          ? typed
          : (index >= 0 ? emergencyRequests[index].details : null),
    );
    if(index >= 0) {
      emergencyRequests[index] = entry;
    }
    else {
      emergencyRequests.add(entry);
    }
    saveEmergencyRequests();
  }

  ({
    String id,
    String trade,
    String status,
    String issue,
    String address,
    String owed,
    DateTime? madeAt,
  })? _domesticHistoryEntry(Object? item) {
    if(item is! Map) {
      return null;
    }
    final trade = item['trade'];
    final status = item['status'];
    if(trade is String && status is String) {
      return (
        id: item['id'] is String ? item['id'] as String : '',
        trade: trade,
        status: status,
        issue: item['issue'] is String ? item['issue'] as String : '',
        address: item['address'] is String ? item['address'] as String : '',
        owed: item['owed'] is String ? item['owed'] as String : '',
        madeAt: _savedTime(item['madeAt']),
      );
    }
    final label = item['label'];
    final owed = item['owed'];
    if(label is! String || owed is! String) {
      return null;
    }
    final splitAt = label.indexOf(' · ');
    return (
      id: '',
      trade: splitAt < 0 ? label : label.substring(0, splitAt),
      status: splitAt < 0 ? '' : label.substring(splitAt + ' · '.length),
      issue: '',
      address: '',
      owed: owed,
      madeAt: null,
    );
  }

  DateTime? _savedTime(Object? value) {
    if(value is! String || value.isEmpty) {
      return null;
    }
    return DateTime.tryParse(value);
  }

  String _scopedEmergencyKey(String userId) {
    return '$_emergencyRequestsKey:$userId';
  }

  String _scopedDomesticKey(String userId) {
    return '$_domesticHistoryKey:$userId';
  }

  Future<void> switchRequestHistory(String userId) async {
    await _historyLoad;
    final next = userId.trim();
    if(next.isEmpty || next == _historyOwnerId) {
      return;
    }
    final prefs = await SharedPreferences.getInstance();
    if(_historyOwnerId.isNotEmpty) {
      await prefs.setString(_scopedEmergencyKey(_historyOwnerId), _encodeEmergencyHistory());
      await prefs.setString(_scopedDomesticKey(_historyOwnerId), _encodeDomesticHistory());
    }
    _historyOwnerId = next;
    emergencyRequests.clear();
    domesticHistory.clear();
    _readEmergencyHistory(prefs, next);
    historyPhotos.clear();
    _readDomesticHistory(prefs, next);
    notifyListeners();
  }

  Future<void> loadRequestHistory() async {
    final prefs = await SharedPreferences.getInstance();
    _photoPrefs = prefs;
    // final rawEmergency = prefs.getString(_emergencyRequestsKey);
    // final decodedEmergency = rawEmergency == null ? null : jsonDecode(rawEmergency);
    // if(decodedEmergency is List) {
    //   final stored = [
    //     for(final item in decodedEmergency)
    //       if(item is Map &&
    //           item['id'] is String &&
    //           item['status'] is String &&
    //           !emergencyRequests.any((request) => request.id == item['id']))
    //         (
    //           id: item['id'] as String,
    //           address: item['address'] is String ? item['address'] as String : null,
    //           happened: item['happened'] is String ? item['happened'] as String : null,
    //           people: item['people'] is int ? item['people'] as int : null,
    //           status: item['status'] as String,
    //         ),
    //   ];
    //   emergencyRequests.insertAll(0, stored);
    // }

    // final rawDomestic = prefs.getString(_domesticHistoryKey);
    // final decodedDomestic = rawDomestic == null ? null : jsonDecode(rawDomestic);
    // if(decodedDomestic is List) {
    //   final stored = [
    //     for(final item in decodedDomestic)
    //       ?_domesticHistoryEntry(item),
    //   ];
    //   domesticHistory.insertAll(0, stored);
    // }
    // notifyListeners();
    await prefs.remove(_emergencyRequestsKey);
    await prefs.remove(_domesticHistoryKey);
  }

  void _readEmergencyHistory(SharedPreferences prefs, String userId) {
    final rawEmergency = prefs.getString(_scopedEmergencyKey(userId));
    final decodedEmergency = rawEmergency == null ? null : jsonDecode(rawEmergency);
    if(decodedEmergency is! List) {
      return;
    }
    final stored = [
      for(final item in decodedEmergency)
        if(item is Map &&
            item['id'] is String &&
            item['status'] is String &&
            !emergencyRequests.any((request) => request.id == item['id']))
          (
            id: item['id'] as String,
            address: item['address'] is String ? item['address'] as String : null,
            happened: item['happened'] is String ? item['happened'] as String : null,
            people: item['people'] is int ? item['people'] as int : null,
            status: item['status'] as String,
            madeAt: _savedTime(item['madeAt']),
            details: item['details'] is String ? item['details'] as String : null,
          ),
    ];
    emergencyRequests.insertAll(0, stored);
  }

  void _readDomesticHistory(SharedPreferences prefs, String userId) {
    final rawDomestic = prefs.getString(_scopedDomesticKey(userId));
    final decodedDomestic = rawDomestic == null ? null : jsonDecode(rawDomestic);
    if(decodedDomestic is! List) {
      return;
    }
    final stored = [
      for(final item in decodedDomestic)
        if(_domesticHistoryEntry(item) case final entry?) entry,
    ];
    domesticHistory.insertAll(0, stored);
    for (final item in decodedDomestic.whereType<Map>()) {
      if (item['id'] is String && item['photoIds'] is List) {
        historyPhotos[item['id']] = (item['photoIds'] as List).whereType<String>().toList();
      }
    }
  }

  String _encodeEmergencyHistory() => jsonEncode([
        for(final request in emergencyRequests)
          {
            'id': request.id,
            'address': request.address,
            'happened': request.happened,
            'people': request.people,
            'status': request.status,
            'madeAt': request.madeAt?.toIso8601String(),
            'details': request.details,
          },
      ]);

  String _encodeDomesticHistory() => jsonEncode([
        for(final entry in domesticHistory)
          {
            'id': entry.id,
            'trade': entry.trade,
            'status': entry.status,
            'issue': entry.issue,
            'address': entry.address,
            'owed': entry.owed,
            if (historyPhotos[entry.id]?.isNotEmpty == true) 'photoIds': historyPhotos[entry.id],
            'madeAt': entry.madeAt?.toIso8601String(),
          },
      ]);

  Future<void> saveEmergencyRequests() async {
    final owner = _historyOwnerId;
    if(owner.isEmpty) {
      return;
    }
    final data = _encodeEmergencyHistory();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_scopedEmergencyKey(owner), data);
  }

  Future<void> saveDomesticHistory() async {
    final owner = _historyOwnerId;
    if(owner.isEmpty) {
      return;
    }
    final data = _encodeDomesticHistory();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_scopedDomesticKey(owner), data);
  }

  void reset() {
    rememberEmergencyRequest();
    _arrivalTimer?.cancel();
    _disconnectFromRequest();
    currentScreen = EmergencyScreen.home;
    requestId = null;
    outcome = null;
    result = null;
    errorMessage = null;
    callerMessage = null;
    hospitalName = null;
    hospitalAddress = null;
    hospitalError = null;
    clearRoute();
    driverAmbulanceLat = null;
    driverAmbulanceLng = null;
    remainingSeconds = 15;
    isRequesting = false;
    isCompleting = false;
    pinLatitude = null;
    pinLongitude = null;
    resolvedAddress = null;
    selectedDetail = null;
    peopleNeedingHelp = null;
    additionalDetails = null;
    detailsFromSpeech = false;
    detailsNotice = null;
    notifyListeners();
  }

  String? _noticeFor(String? incident, int? people) {
    if(incident == null && people == null) {
      return 'Fill in what happened and how many people need help.';
    }
    if(incident == null) {
      return 'Fill in what happened.';
    }
    if(people == null) {
      return 'Fill in how many people need help.';
    }
    return null;
  }

  String? _allowedIncident(Object? value) {
    if(value is String && _incidents.contains(value)) {
      return value;
    }
    return null;
  }

  int? _allowedPeople(Object? value) {
    final count = value is num ? value.toInt() : int.tryParse('$value');
    if(count == null || count < 1 || count > 4) {
      return null;
    }
    return count;
  }

  String? _allowedDetails(Object? value) {
    if(value is! String) {
      return null;
    }
    final trimmed = value.trim();
    if(trimmed.isEmpty || trimmed.toLowerCase() == 'null') {
      return null;
    }
    return trimmed;
  }

  Map<String, dynamic>? _readSpeechJson(String raw) {
    var text = raw.trim();
    if(text.startsWith('```')) {
      final firstLine = text.indexOf('\n');
      if(firstLine >= 0) {
        text = text.substring(firstLine + 1);
      }
      if(text.endsWith('```')) {
        text = text.substring(0, text.length - 3);
      }
      text = text.trim();
    }

    final start = text.indexOf('{');
    final end = text.lastIndexOf('}');
    if(start < 0 || end <= start) {
      return null;
    }

    try {
      final decoded = jsonDecode(text.substring(start, end + 1));
      if(decoded is Map<String, dynamic>) {
        return decoded;
      }
      if(decoded is Map) {
        return decoded.map((key, value) => MapEntry('$key', value));
      }
    } catch (_) {
      return null;
    }
    return null;
  }

  Future<String?> _transcribeClip(List<int> bytes) async {
    final upload = await http
        .post(
          Uri.parse(
            'https://generativelanguage.googleapis.com/upload/v1beta/files',
          ),
          headers: {
            'x-goog-api-key': geminiApiKey,
            'X-Goog-Upload-Protocol': 'raw',
            'X-Goog-Upload-Command': 'upload, finalize',
            'X-Goog-Upload-Header-Content-Length': '${bytes.length}',
            'X-Goog-Upload-Header-Content-Type': 'audio/mp4',
            'Content-Type': 'audio/mp4',
          },
          body: bytes,
        )
        .timeout(const Duration(seconds: 45));
    final uploaded = upload.statusCode == 200
        ? jsonDecode(upload.body)
        : null;
    final file = uploaded is Map ? uploaded['file'] : null;
    final uri = file is Map ? file['uri'] : null;
    if(uri is! String || uri.isEmpty) {
      return null;
    }

    final response = await http
        .post(
          Uri.parse(
            'https://generativelanguage.googleapis.com/v1beta/interactions',
          ),
          headers: {
            'Content-Type': 'application/json',
            'x-goog-api-key': geminiApiKey,
          },
          body: jsonEncode({
            'model': geminiTranscribeModel,
            'input': [
              {
                'type': 'audio',
                'uri': uri,
                'mime_type': 'audio/mp4',
              },
            ],
            'generation_config': {
              'transcription_config': {
                'language_codes': ['en-US', 'ur-PK'],
              },
            },
          }),
        )
        .timeout(const Duration(seconds: 45));
    final decodedOk = response.statusCode == 200
        ? jsonDecode(response.body)
        : null;
    if(decodedOk is! Map) {
      return null;
    }

    final outputText = decodedOk['output_text'];
    if(outputText is String && outputText.trim().isNotEmpty) {
      return outputText.trim();
    }

    final buffer = StringBuffer();
    final steps = decodedOk['steps'];
    if(steps is List) {
      for(final step in steps) {
        if(step is! Map) {
          continue;
        }
        final content = step['content'];
        if(content is! List) {
          continue;
        }
        for(final item in content) {
          if(item is Map && item['text'] is String) {
            buffer.write(item['text']);
          }
        }
      }
    }
    final text = buffer.toString().trim();
    if(text.isEmpty) {
      return null;
    }
    return text;
  }

  Future<String?> _geminiText(
    String model,
    List<Map<String, dynamic>> parts,
  ) async {
    final response = await http
        .post(
          Uri.parse(
            'https://generativelanguage.googleapis.com/v1beta/models/$model:generateContent',
          ).replace(queryParameters: {'key': geminiApiKey}),
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode({
            'contents': [
              {'parts': parts},
            ],
          }),
        )
        .timeout(const Duration(seconds: 45));
    if(response.statusCode != 200) {
      return null;
    }

    final decoded = jsonDecode(response.body);
    if(decoded is! Map) {
      return null;
    }
    final candidates = decoded['candidates'];
    if(candidates is! List || candidates.isEmpty || candidates.first is! Map) {
      return null;
    }
    final content = (candidates.first as Map)['content'];
    if(content is! Map) {
      return null;
    }
    final responseParts = content['parts'];
    if(responseParts is! List) {
      return null;
    }

    final buffer = StringBuffer();
    for(final part in responseParts) {
      if(part is Map && part['text'] is String) {
        buffer.write(part['text']);
      }
    }
    final text = buffer.toString().trim();
    if(text.isEmpty) {
      return null;
    }
    return text;
  }

  void _connectToRequest(String id) {
    _socketConnected = true;
    final generation = _sessionGeneration;
    bool isCurrent() => !_disposed && generation == _sessionGeneration &&
        requestId == id;
    _emergencySocketService.connect(
      requestId: id,
      onOutcome: (newOutcome) {
        if(!isCurrent()) {
          return;
        }
        outcome = newOutcome;
        notifyListeners();
      },
      onAssigned: (incoming) {
        if(!isCurrent() || incoming.requestId != id) {
          return;
        }
        result = incoming;
        rememberEmergencyRequest();
        beginCallerLeg(incoming);
        if(currentScreen == EmergencyScreen.emergencySearch ||
            currentScreen == EmergencyScreen.emergencyBusy) {
          currentScreen = EmergencyScreen.emergencyAssigned;
          _startArrivalSimulation();
        }
        notifyListeners();
      },
      onSearchEnded: () {
        if(isCurrent() && currentScreen == EmergencyScreen.emergencySearch) {
          currentScreen = EmergencyScreen.emergencyBusy;
          notifyListeners();
        }
      },
      onPickedUp: (call) {
        if(isCurrent()) {
          receivePickup(call);
        }
      },
      onReconnected: () {
        if(isCurrent()) {
          _catchUpAfterReconnect();
        }
      },
      onCallerMessage: (message, assignment) {
        if(isCurrent()) {
          receiveCallerMessage(message, assignment: assignment);
        }
      },
      onCompleted: (_) {
        if(!isCurrent()) {
          return;
        }
        final current = result;
        if(current != null) {
          result = EmergencyRequestResult(
            requestId: current.requestId,
            status: 'COMPLETED',
            assignedAmbulance: current.assignedAmbulance,
            consideredNearest: current.consideredNearest,
            pickupLatitude: current.pickupLatitude,
            pickupLongitude: current.pickupLongitude,
            updatedAt: current.updatedAt,
          );
          rememberEmergencyRequest();
        }
        _arrivalTimer?.cancel();
        isCompleting = false;
        currentScreen = EmergencyScreen.emergencyComplete;
        _disconnectFromRequest();
        notifyListeners();
      },
    );
  }

  void receiveCallerMessage(String message, {AmbulanceAssignment? assignment}) {
    callerMessage = message;
    final current = result;
    if(assignment != null && current != null) {
      result = EmergencyRequestResult(
        requestId: current.requestId,
        status: current.status,
        assignedAmbulance: assignment,
        consideredNearest: current.consideredNearest,
        pickupLatitude: current.pickupLatitude,
        pickupLongitude: current.pickupLongitude,
        updatedAt: current.updatedAt,
      );
    }
    notifyListeners();
  }

  void receivePickup(EmergencyCall call) {
    if(call.requestId != requestId) {
      return;
    }
    if(routeLeg >= 2) {
      return;
    }

    final name = call.hospitalName?.trim() ?? '';
    final address = call.hospitalAddress?.trim() ?? '';
    if(name.isEmpty || address.isEmpty) {
      hospitalError = 'The ambulance picked you up, but the hospital was not sent.';
      notifyListeners();
      return;
    }

    _arrivalTimer?.cancel();
    hospitalName = name;
    hospitalAddress = address;
    hospitalError = null;
    currentScreen = EmergencyScreen.emergencyArrived;
    startRouteLeg(
      leg: 2,
      fromLat: call.pickupLatitude ?? result?.pickupLatitude,
      fromLng: call.pickupLongitude ?? result?.pickupLongitude,
      toLat: call.hospitalLatitude,
      toLng: call.hospitalLongitude,
    );
    notifyListeners();
  }

  Future<void> _catchUpAfterReconnect() async {
    final id = requestId;
    final before = currentScreen;
    if(id == null || !{
      EmergencyScreen.emergencySearch,
      EmergencyScreen.emergencyBusy,
      EmergencyScreen.emergencyAssigned,
      EmergencyScreen.emergencyEnRoute,
      EmergencyScreen.emergencyApproaching,
      EmergencyScreen.emergencyArrived,
    }.contains(before)) {
      return;
    }
    final generation = _sessionGeneration;

    try {
      final call = await _emergencyService.loadEmergencyRequest(id);
      if(_disposed || generation != _sessionGeneration ||
          requestId != id || call.requestId != id ||
          currentScreen != before) {
        return;
      }
      final current = result;
      if(current?.updatedAt != null && call.updatedAt != null &&
          call.updatedAt!.isBefore(current!.updatedAt!)) {
        return;
      }
      if(_hospitalLegStatuses.contains(call.status)) {
        if(routeLeg < 2) {
          receivePickup(call);
        }
      }
      else if(_closedCallStatuses.contains(call.status)) {
        _showSavedEmergency(call);
        if(call.status == 'CANCELLED') {
          goTo(EmergencyScreen.home);
        }
      }
      else if((before == EmergencyScreen.emergencySearch ||
          before == EmergencyScreen.emergencyBusy) && call.assignment != null) {
        _showSavedEmergency(call);
      }
    } catch(_) {
    }
  }

  void _startArrivalSimulation() {
    _arrivalTimer?.cancel();
    final durationMs = routeDurationMs;
    final started = routeStartedAt ?? DateTime.now();
    var lastElapsedMs = DateTime.now().difference(started).inMilliseconds;
    remainingSeconds = math.max(0, ((durationMs - lastElapsedMs) / 1000).ceil());
    _arrivalTimer = Timer.periodic(const Duration(milliseconds: 100), (timer) {
      final elapsedMs = DateTime.now().difference(started).inMilliseconds;
      final leftMs = durationMs - elapsedMs;
      final enRouteAtMs = durationMs * 3 / 15;
      final reachedEnRoute = lastElapsedMs < enRouteAtMs && elapsedMs >= enRouteAtMs;
      lastElapsedMs = elapsedMs;
      final screenBefore = currentScreen;
      final secondsBefore = remainingSeconds;

      if(leftMs <= 0) {
        remainingSeconds = 0;
        timer.cancel();
        currentScreen = EmergencyScreen.emergencyApproaching;
        notifyListeners();
        return;
      }
      else if(leftMs <= durationMs * 4 / 15) {
        currentScreen = EmergencyScreen.emergencyApproaching;
      }
      else if(reachedEnRoute) {
        currentScreen = EmergencyScreen.emergencyEnRoute;
      }
      remainingSeconds = (leftMs / 1000).ceil();

      if(currentScreen != screenBefore || remainingSeconds != secondsBefore) {
        notifyListeners();
      }
    });
  }

  Future<void> _completeEmergencyRequest() async {
    final id = requestId;
    if(id == null ||
        isCompleting && currentScreen != EmergencyScreen.emergencyArrived) {
      return;
    }

    isCompleting = true;
    errorMessage = null;
    notifyListeners();

    try {
      await Future<void>.delayed(const Duration(seconds: 1));
      await _emergencyService.completeEmergencyRequest(requestId: id);
      isCompleting = false;
      currentScreen = EmergencyScreen.emergencyComplete;
      _disconnectFromRequest();
    } catch (_) {
      isCompleting = false;
      errorMessage = 'The ambulance arrived, but the request could not be completed. Try again.';
    }

    notifyListeners();
  }

  void _disconnectFromRequest() {
    if(_socketConnected) {
      _emergencySocketService.disconnect();
      _socketConnected = false;
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _arrivalTimer?.cancel();
    _routeTimer?.cancel();
    _offlineTimer?.cancel();
    _radioWatch.cancel();
    _disconnectFromRequest();
    _emergencySocketService.disconnectDriver();
    _emergencySocketService.disconnectProvider();
    _emergencySocketService.disconnectDomestic();
    super.dispose();
  }
}
