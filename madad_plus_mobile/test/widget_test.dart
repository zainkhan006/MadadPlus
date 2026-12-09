import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:madad_plus_mobile/emergency_flow.dart';
import 'package:madad_plus_mobile/main.dart';
import 'package:madad_plus_mobile/services/emergency_outcome.dart';
import 'package:madad_plus_mobile/services/job_photos.dart';
import 'package:madad_plus_mobile/services/emergency_request_state.dart';
import 'package:madad_plus_mobile/services/emergency_service.dart';
import 'package:madad_plus_mobile/services/emergency_socket_service.dart';
import 'package:madad_plus_mobile/services/provider_notifier.dart';
import 'package:madad_plus_mobile/theme/app_theme.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  for(final role in [AccountPath.user, AccountPath.driver, AccountPath.provider]) {
    testWidgets('${role.name} stays signed in on launch until signing out', (tester) async {
      final first = testSession();
      await reachSignIn(tester, first.state);
      switch(role) {
        case AccountPath.user:
          await submitCallerName(tester, 'Hal Jordan');
        case AccountPath.driver:
          await submitStaffName(tester, 'Sign in as driver', 'Sara Khan');
        case AccountPath.provider:
          await submitStaffName(tester, 'Sign in as provider', 'Karachi Plumbers');
        case AccountPath.signIn:
          fail('A role is required.');
      }
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('mobileSession'), isNull);
      await tapText(tester, 'VERIFY');
      await pumpAsync(tester);
      if(role == AccountPath.provider) {
        first.api.jobs.add(first.api.booking(
          requestId: 'provider-active',
          description: 'Leaking pipe',
          address: 'Clifton Block 5',
        ));
        first.state.openJob('provider-active');
        await first.state.acceptJob();
        await pumpAsync(tester);
      }
      await tester.pumpWidget(const SizedBox());
      first.state.dispose();

      final next = testSession();
      next.api.jobs.addAll(first.api.jobs);
      await tester.pumpWidget(MyApp(requestState: next.state));
      await pumpAsync(tester);
      expect(next.state.hasSession, isTrue);
      switch(role) {
        case AccountPath.user:
          expect(find.text('How can we help?'), findsOneWidget);
          expect(next.state.signedInUserId, 'user-demo');
          await tapText(tester, 'Profile');
          await tapText(tester, 'Sign out');
        case AccountPath.driver:
          expect(next.state.currentScreen, EmergencyScreen.driverJob);
          expect(next.state.driverId, 'drv-1');
          expect(next.state.driverCall?.requestId, 'req-1');
          next.state.signOutDriver();
        case AccountPath.provider:
          expect(find.text('Provider dashboard'), findsOneWidget);
          expect(next.state.providerProfile?.id, 'prov-1');
          expect(next.state.activeJob?.requestId, 'provider-active');
          next.state.signOutProvider();
        case AccountPath.signIn:
          fail('A role is required.');
      }
      await pumpAsync(tester);
      expect(next.state.currentScreen, EmergencyScreen.login);
      expect(prefs.getString('mobileSession'), isNull);
      await tester.pumpWidget(const SizedBox());
      next.state.dispose();

      final signedOut = testSession();
      await tester.pumpWidget(MyApp(requestState: signedOut.state));
      await pumpAsync(tester);
      expect(find.text('GET STARTED'), findsOneWidget);
      expect(signedOut.state.hasSession, isFalse);
    });
  }

  testWidgets('returning from the phone home preserves the caller screen', (tester) async {
    final session = testSession();
    await reachHome(tester, session.state);
    await tapText(tester, 'Profile');
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await pumpAsync(tester);
    expect(session.state.currentScreen, EmergencyScreen.profile);
    expect(session.state.signedInUserId, 'user-demo');
  });

  testWidgets('a live ambulance request resumes and can be reopened after launch', (tester) async {
    final first = await reachAmbulanceRequest(tester);
    first.api.scriptedEmergencyResult = const EmergencyRequestResult(
      requestId: 'existing-ambulance',
      status: 'QUEUED',
      assignedAmbulance: null,
      consideredNearest: null,
      searching: true,
    );
    await tapText(tester, 'REQUEST NOW');
    await pumpAsync(tester);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await pumpAsync(tester);
    expect(first.state.currentScreen, EmergencyScreen.emergencySearch);
    expect(first.state.requestId, 'existing-ambulance');
    expect(first.api.emergencyPosts, 1);
    await tester.pumpWidget(const SizedBox());
    first.state.dispose();

    final next = testSession();
    next.api.savedCall = const EmergencyCall(
      requestId: 'existing-ambulance',
      status: 'QUEUED',
      pickupAddress: 'Clifton Block 5',
      emergencyDescription: 'Accident',
      peopleCount: 2,
      callerPhone: '+92 300 0000001',
      hospitalName: null,
      hospitalAddress: null,
      assignedDriverId: null,
    );
    await tester.pumpWidget(MyApp(requestState: next.state));
    await pumpAsync(tester);
    expect(find.text('How can we help?'), findsOneWidget);
    await tapText(tester, 'Requests');
    await tapText(tester, 'Accident');
    await pumpAsync(tester);
    expect(next.state.requestId, 'existing-ambulance');
    expect(next.socket.joinedEmergencyId, 'existing-ambulance');
    expect(next.api.emergencyPosts, 0);
  });

  testWidgets('a live service request resumes and can be reopened after launch', (tester) async {
    final first = testSession();
    await reachHome(tester, first.state);
    first.state.chooseProvider(first.api.providers.first);
    await first.state.confirmDomestic();
    await pumpAsync(tester);
    expect(first.state.currentScreen, EmergencyScreen.domesticJob);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await pumpAsync(tester);
    expect(first.state.currentScreen, EmergencyScreen.domesticJob);
    expect(first.api.domesticPosts, 1);
    await tester.pumpWidget(const SizedBox());
    first.state.dispose();

    final next = testSession();
    next.api.jobs.addAll(first.api.jobs);
    await tester.pumpWidget(MyApp(requestState: next.state));
    await pumpAsync(tester);
    expect(find.text('How can we help?'), findsOneWidget);
    await tapText(tester, 'Requests');
    await tapText(tester, 'Domestic');
    await tester.pumpAndSettle();
    await tapText(tester, 'Plumber');
    await pumpAsync(tester);
    expect(next.state.domesticBooking?.requestId, 'dom-1');
    expect(next.socket.joinedDomesticId, 'dom-1');
    expect(next.api.domesticPosts, 0);
    expect(next.api.cancelCalls, 0);
  });

  testWidgets('with no home location, use my current location asks for one', (
    WidgetTester tester,
  ) async {
    final session = testSession();
    await reachHome(tester, session.state);

    expect(find.text('Karachi, DHA Phase 5'), findsOneWidget);
    await tapText(tester, 'Karachi, DHA Phase 5');
    expect(find.text('Where are you?'), findsOneWidget);
    expect(find.text('No saved locations yet.'), findsOneWidget);
    expect(find.widgetWithText(TextField, 'Address'), findsOneWidget);

    await tester.tap(find.byTooltip('Back'));
    await tester.pump();
    await tapText(tester, 'Emergency help');
    await tapText(tester, 'Ambulance');

    final findMine = tester.getTopLeft(find.text('Find my location')).dy;
    final useMine = tester.getTopLeft(find.text('Use my current location')).dy;
    final address = tester
        .getTopLeft(find.widgetWithText(TextField, 'Address'))
        .dy;
    expect(findMine < useMine, isTrue);
    expect(useMine < address, isTrue);

    await tapText(tester, 'Use my current location');
    expect(
      find.text('Set a location from the home address first.'),
      findsOneWidget,
    );
    expect(session.state.pinLatitude, isNull);
  });

  testWidgets('no wifi and no mobile data waits 30 seconds, then offline mode', (
    WidgetTester tester,
  ) async {
    final radio = StreamController<bool>();
    addTearDown(radio.close);
    final session = testSession(radioStream: radio.stream);
    await reachHome(tester, session.state);

    radio.add(false);
    await tester.pump();
    final spinner = tester.getTopLeft(find.byType(CircularProgressIndicator)).dy;
    final word = tester.getTopLeft(find.text('reconnecting....')).dy;
    expect(spinner < word, isTrue);
    expect(find.byTooltip('Retry connection'), findsNothing);
    expect(find.text('Where is the emergency?'), findsNothing);

    await tester.pump(const Duration(seconds: 30));
    expect(find.text('offline, switching to offline mode'), findsOneWidget);

    await tester.pump(const Duration(seconds: 3));
    await tester.pump();
    expect(find.text('offline, switching to offline mode'), findsNothing);
    expect(find.text('Where is the emergency?'), findsOneWidget);
    expect(find.text('Find my location'), findsOneWidget);
    expect(find.text('Use my current location'), findsOneWidget);
    expect(find.byType(TextField), findsNothing);
    expect(find.text('Show on map'), findsNothing);
    expect(find.text('CONTINUE'), findsNothing);
    expect(find.byTooltip('Retry connection'), findsOneWidget);
  });

  testWidgets('a link back at 10 seconds restores the screen with no popup', (
    WidgetTester tester,
  ) async {
    final radio = StreamController<bool>();
    addTearDown(radio.close);
    final session = testSession(radioStream: radio.stream);
    await reachHome(tester, session.state);
    expect(find.text('Karachi, DHA Phase 5'), findsOneWidget);

    radio.add(false);
    await tester.pump();
    expect(find.text('reconnecting....'), findsOneWidget);

    await tester.pump(const Duration(seconds: 10));
    radio.add(true);
    await tester.pump();
    expect(find.text('reconnecting....'), findsNothing);
    expect(find.text('Karachi, DHA Phase 5'), findsOneWidget);

    await tester.pump(const Duration(seconds: 25));
    expect(find.text('offline, switching to offline mode'), findsNothing);
    expect(find.text('Karachi, DHA Phase 5'), findsOneWidget);
  });

  testWidgets('offline mode lists saved hospitals nearest first after a pin', (
    WidgetTester tester,
  ) async {
    SharedPreferences.setMockInitialValues({
      'homePlaces:user-demo': jsonEncode([
        {'address': 'Clifton Block 5', 'latitude': 24.8138, 'longitude': 67.0300},
      ]),
      'homeChosen:user-demo': 'Clifton Block 5',
      'savedHospitals': jsonEncode([
        {
          'id': 'h-far',
          'name': 'South City Hospital',
          'phone': '021 555 0101',
          'lat': 24.9000,
          'lng': 67.1000,
        },
        {
          'id': 'h-near',
          'name': 'Parklane Hospital',
          'phone': '021 555 0202',
          'lat': 24.8146,
          'lng': 67.0298,
        },
      ]),
    });
    final radio = StreamController<bool>();
    addTearDown(radio.close);
    final session = testSession(radioStream: radio.stream);
    await reachHome(tester, session.state);
    await reachOfflineMode(tester, radio);

    expect(find.text('Parklane Hospital'), findsNothing);
    await tapText(tester, 'Use my current location');

    final near = tester.getTopLeft(find.text('Parklane Hospital')).dy;
    final far = tester.getTopLeft(find.text('South City Hospital')).dy;
    expect(near < far, isTrue);

    final distances = find.textContaining('km away');
    expect(distances, findsNWidgets(2));
    for(final element in distances.evaluate()) {
      final line = (element.widget as Text).data!;
      expect(RegExp(r'^\d+\.\d{2} km away$').hasMatch(line), isTrue);
    }
    final nearDistance = tester.getTopLeft(distances.first).dy;
    expect(near < nearDistance, isTrue);
    expect(nearDistance < far, isTrue);

    expect(find.text('021 555 0202'), findsOneWidget);
    expect(find.widgetWithText(OutlinedButton, '021 555 0202'), findsOneWidget);
    expect(find.widgetWithText(OutlinedButton, '021 555 0101'), findsOneWidget);
  });

  testWidgets('the retry arrow runs the wait again and a quiet link stays offline', (
    WidgetTester tester,
  ) async {
    final radio = StreamController<bool>();
    addTearDown(radio.close);
    final session = testSession(radioStream: radio.stream);
    await reachHome(tester, session.state);
    await reachOfflineMode(tester, radio);

    await tester.tap(find.byTooltip('Retry connection'));
    await tester.pump();
    expect(find.text('reconnecting....'), findsOneWidget);
    expect(find.text('Where is the emergency?'), findsNothing);

    await tester.pump(const Duration(seconds: 30));
    expect(find.text('offline, switching to offline mode'), findsOneWidget);
    await tester.pump(const Duration(seconds: 3));
    await tester.pump();
    expect(find.text('Where is the emergency?'), findsOneWidget);

    radio.add(true);
    await tester.pump();
    await tester.pump(const Duration(seconds: 40));
    expect(find.text('Where is the emergency?'), findsOneWidget);
    expect(find.text('reconnecting....'), findsNothing);

    await tester.tap(find.byTooltip('Retry connection'));
    await tester.pump();
    expect(find.text('Where is the emergency?'), findsNothing);
    expect(find.text('Karachi, DHA Phase 5'), findsOneWidget);
  });

  testWidgets('Find my location gives up when no position arrives', (
    WidgetTester tester,
  ) async {
    GeolocatorPlatform.instance = FakeGeolocator();
    final session = testSession();
    await reachHome(tester, session.state);
    await tapText(tester, 'Karachi, DHA Phase 5');
    await tapText(tester, 'Find my location');
    await tester.pump(const Duration(seconds: 16));
    await tester.pump();

    expect(
      find.text('Your location took too long to find. Type the address instead.'),
      findsOneWidget,
    );
    expect(find.text('Where are you?'), findsOneWidget);
    expect(session.state.homePlaces, isEmpty);
  });

  testWidgets('Find my location opens home with that address', (
    WidgetTester tester,
  ) async {
    GeolocatorPlatform.instance = FakeGeolocator(
      position: Position(
        longitude: 67.03,
        latitude: 24.8138,
        timestamp: DateTime(2026, 10, 29),
        accuracy: 5,
        altitude: 0,
        altitudeAccuracy: 0,
        heading: 0,
        headingAccuracy: 0,
        speed: 0,
        speedAccuracy: 0,
      ),
    );
    final session = testSession();
    await reachHome(tester, session.state);
    await tapText(tester, 'Karachi, DHA Phase 5');
    await tapText(tester, 'Find my location');
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 300)),
    );
    await tester.pump();
    await tester.pump();

    expect(find.text('How can we help?'), findsOneWidget);
    expect(find.text('Where are you?'), findsNothing);
    expect(session.state.homePlaces.length, 1);
    expect(session.state.homePlaces.first.address, 'Current location');
    expect(session.state.homeAddress, 'Current location');
    expect(find.text('Current location'), findsOneWidget);
  });

  testWidgets('a saved home location shows in the title and drops the pin', (
    WidgetTester tester,
  ) async {
    SharedPreferences.setMockInitialValues({
      'homePlaces:user-demo':
          '[{"address":"Clifton Block 5","latitude":24.8138,"longitude":67.03}]',
      'homeChosen:user-demo': 'Clifton Block 5',
    });
    final session = testSession();
    await reachHome(tester, session.state);
    await pumpAsync(tester);

    expect(find.text('Clifton Block 5'), findsOneWidget);
    expect(find.text('Karachi, DHA Phase 5'), findsNothing);

    await tapText(tester, 'Emergency help');
    await tapText(tester, 'Ambulance');
    await tapText(tester, 'Use my current location');

    expect(session.state.pinLatitude, 24.8138);
    expect(session.state.pinLongitude, 67.03);
    expect(session.state.resolvedAddress, 'Clifton Block 5');
    expect(
      find.text('Set a location from the home address first.'),
      findsNothing,
    );
  });

  testWidgets('saved requests show after the app restarts', (
    WidgetTester tester,
  ) async {
    SharedPreferences.setMockInitialValues({
      'emergencyRequests:user-demo':
          '[{"id":"req-9","address":"Clifton Block 5","happened":"Accident",'
          '"people":3,"status":"COMPLETED"}]',
      'domesticHistory:user-demo':
          '[{"label":"Plumber · Completed","owed":"Amount owed: Rs. 2500"}]',
      'emergencyRequests':
          '[{"id":"req-shared","address":"Shared road","happened":"Cardiac",'
          '"people":1,"status":"COMPLETED"}]',
      'domesticHistory':
          '[{"label":"Electrician · Completed","owed":"Amount owed: Rs. 9000"}]',
    });
    final session = testSession();
    await reachHome(tester, session.state);
    await pumpAsync(tester);

    await tapText(tester, 'Requests');
    expect(find.text('Clifton Block 5'), findsOneWidget);
    expect(find.text('Accident'), findsOneWidget);
    expect(find.text('3 people'), findsOneWidget);
    expect(find.text('Finished'), findsOneWidget);
    expect(find.text('No emergency request yet.'), findsNothing);

    await tapText(tester, 'Domestic');
    await tester.pumpAndSettle();
    expect(find.text('Plumber'), findsOneWidget);
    expect(find.text('Completed'), findsOneWidget);
    expect(find.text('Amount owed'), findsOneWidget);
    expect(find.text('Rs. 2500'), findsOneWidget);
    expect(find.text('Problem'), findsNothing);
    expect(find.text('Cardiac'), findsNothing);
    expect(find.text('Electrician'), findsNothing);
    expect(find.text('Shared road'), findsNothing);
  });

  testWidgets('a request stays on the account that made it', (
    WidgetTester tester,
  ) async {
    SharedPreferences.setMockInitialValues({
      'emergencyRequests:user-demo':
          '[{"id":"req-hal","address":"Clifton Block 5","happened":"Accident",'
          '"people":2,"status":"COMPLETED"}]',
      'domesticHistory:user-demo':
          '[{"id":"dom-hal","trade":"Plumber","status":"Completed","issue":"Leak",'
          '"address":"Clifton Block 5","owed":"Amount owed: Rs. 2500"}]',
      'emergencyRequests:user-ibad':
          '[{"id":"req-ibad","address":"DHA Phase 5","happened":"Cardiac",'
          '"people":1,"status":"COMPLETED"}]',
      'domesticHistory:user-ibad':
          '[{"id":"dom-ibad","trade":"Electrician","status":"Completed",'
          '"issue":"Wiring","address":"DHA Phase 5","owed":"Amount owed: Rs. 1800"}]',
      'homePlaces:user-demo':
          '[{"address":"Private address","latitude":24.81,"longitude":67.03}]',
      'homeChosen:user-demo': 'Private address',
    });
    final session = testSession();
    session.api.callers.add(
      const CallerRow(
        id: 'user-ibad',
        name: 'Ibad Khan',
        phone: '+92 300 0000002',
      ),
    );
    await reachHome(tester, session.state);
    await pumpAsync(tester);
    expect(session.state.homeAddress, 'Private address');

    await tapText(tester, 'Requests');
    expect(find.text('Accident'), findsOneWidget);
    expect(find.text('Cardiac'), findsNothing);

    await tapText(tester, 'Profile');
    await tapText(tester, 'Sign out');
    await submitCallerName(tester, 'Ibad Khan');
    await tapText(tester, 'VERIFY');
    await tapText(tester, 'Requests');
    expect(find.text('Cardiac'), findsOneWidget);
    expect(find.text('Accident'), findsNothing);
    expect(find.text('DHA Phase 5'), findsOneWidget);
    expect(find.text('Clifton Block 5'), findsNothing);
    expect(session.state.homeAddress, isNull);
    await tester.pumpWidget(const SizedBox());
    session.state.dispose();
    final next = testSession();
    await tester.pumpWidget(MyApp(requestState: next.state));
    await pumpAsync(tester);
    expect(next.state.signedInUserId, 'user-ibad');
    expect(next.state.emergencyRequests.single.id, 'req-ibad');
    expect(next.state.homeAddress, isNull);
  });

  testWidgets('customer can reach the ambulance confirmation screen', (
    WidgetTester tester,
  ) async {
    final session = testSession();
    await tester.pumpWidget(MyApp(requestState: session.state));

    expect(find.text('Madad+'), findsOneWidget);

    await tester.tap(find.text('GET STARTED'));
    await tester.pump();
    await tester.tap(find.text('CONTINUE'));
    await tester.pump();
    await submitCallerName(tester, 'hal jordan');
    await tester.tap(find.text('VERIFY'));
    await tester.pump();
    await tester.tap(find.text('Emergency help'));
    await tester.pump();
    await tester.tap(find.text('Ambulance'));
    await tester.pump();
    session.state.setTestAmbulanceRequest(
      latitude: 24.8138,
      longitude: 67.0300,
      address: 'Clifton Block 5',
      incident: 'Accident',
      people: 2,
    );
    await tester.pump();
    await tester.ensureVisible(find.text('CONTINUE'));
    await tester.pump();
    await tester.tap(find.text('CONTINUE'));
    await tester.pump();
    expect(find.text('Type the details instead'), findsOneWidget);
    session.state.goTo(EmergencyScreen.emergencyDetails);
    await tester.pump();
    await tester.tap(find.text('CONTINUE NOW'));
    await tester.pump();

    expect(find.text('REQUEST NOW'), findsOneWidget);
    expect(find.text('Clifton Block 5'), findsOneWidget);
    expect(session.api.emergencyPosts, 0);
  });

  testWidgets('an assigned ambulance leaves the finding help spinner', (
    WidgetTester tester,
  ) async {
    final session = await reachAmbulanceRequest(tester);
    session.api.scriptedEmergencyResult = EmergencyRequestResult(
      requestId: 'req-assigned',
      status: 'ASSIGNED',
      assignedAmbulance: const AmbulanceAssignment(
        id: 'amb-1',
        label: 'A-01',
        latitude: 24.805,
        longitude: 67.0375,
      ),
      consideredNearest: null,
      pickupLatitude: 24.8138,
      pickupLongitude: 67.03,
    );

    await tapText(tester, 'REQUEST NOW');
    await pumpAsync(tester);

    expect(find.text('Ambulance is on its way'), findsOneWidget);
    expect(find.text('Finding help'), findsNothing);
    expect(find.text('FINDING HELP NOW'), findsNothing);
    expect(session.api.emergencyPosts, 1);

    await tester.pumpWidget(const SizedBox.shrink());
    session.state.dispose();
  });

  testWidgets('a queued ambulance request leaves the finding help spinner', (
    WidgetTester tester,
  ) async {
    final session = await reachAmbulanceRequest(tester);
    session.api.scriptedEmergencyResult = const EmergencyRequestResult(
      requestId: 'req-queued',
      status: 'QUEUED',
      assignedAmbulance: null,
      consideredNearest: null,
    );

    await tapText(tester, 'REQUEST NOW');
    await pumpAsync(tester);

    expect(find.text('All ambulances are busy'), findsOneWidget);
    expect(find.text('Finding help'), findsNothing);
    expect(find.text('FINDING HELP NOW'), findsNothing);
    expect(session.api.emergencyPosts, 1);
  });

  testWidgets('a searching ambulance request waits, then shows the ambulance', (
    WidgetTester tester,
  ) async {
    final session = await reachAmbulanceRequest(tester);
    session.api.scriptedEmergencyResult = const EmergencyRequestResult(
      requestId: 'req-search',
      status: 'QUEUED',
      assignedAmbulance: null,
      consideredNearest: null,
      searching: true,
    );

    await tapText(tester, 'REQUEST NOW');
    await pumpAsync(tester);

    expect(find.text('FINDING HELP NOW'), findsOneWidget);
    expect(find.text('All ambulances are busy'), findsNothing);

    final assigned = EmergencyRequestResult(
      requestId: 'req-search',
      status: 'ASSIGNED',
      assignedAmbulance: const AmbulanceAssignment(
        id: 'amb-1',
        label: 'A-01',
        latitude: 24.805,
        longitude: 67.0375,
      ),
      consideredNearest: null,
      pickupLatitude: 24.8138,
      pickupLongitude: 67.03,
    );
    session.socket.outcomeListener!(createEmergencyOutcome(assigned));
    session.socket.assignedListener!(assigned);
    await tester.pump();

    expect(find.text('Ambulance is on its way'), findsOneWidget);
    expect(find.text('A-01 was assigned.'), findsOneWidget);
    expect(find.text('FINDING HELP NOW'), findsNothing);

    await tester.pumpWidget(const SizedBox.shrink());
    session.state.dispose();
  });

  testWidgets('a search that runs out of ambulances tells the caller', (
    WidgetTester tester,
  ) async {
    final session = await reachAmbulanceRequest(tester);
    session.api.scriptedEmergencyResult = const EmergencyRequestResult(
      requestId: 'req-search',
      status: 'QUEUED',
      assignedAmbulance: null,
      consideredNearest: null,
      searching: true,
    );

    await tapText(tester, 'REQUEST NOW');
    await pumpAsync(tester);
    expect(find.text('FINDING HELP NOW'), findsOneWidget);

    session.socket.searchEndedListener!();
    await tester.pump();

    expect(find.text('All ambulances are busy'), findsOneWidget);
    expect(find.text('FINDING HELP NOW'), findsNothing);
  });

  testWidgets('a timed out ambulance request leaves the finding help spinner', (
    WidgetTester tester,
  ) async {
    final session = await reachAmbulanceRequest(tester);
    session.api.scriptedEmergencyError = TimeoutException(
      'The server did not answer.',
    );

    await tapText(tester, 'REQUEST NOW');
    await pumpAsync(tester);

    expect(
      find.text(
        'The server was asleep and is waking up now, so tap request again.',
      ),
      findsOneWidget,
    );
    expect(find.text('Finding help'), findsNothing);
    expect(find.text('FINDING HELP NOW'), findsNothing);
    expect(session.api.emergencyPosts, 1);
  });

  testWidgets('sign out returns the driver to login', (WidgetTester tester) async {
    final session = testSession(withCall: false);
    await reachSignIn(tester, session.state);
    await submitStaffName(tester, 'Sign in as driver', 'Sara Khan');
    await tapText(tester, 'VERIFY');
    await pumpAsync(tester);

    expect(find.text('Sign out'), findsOneWidget);
    expect(find.text('Change ambulance'), findsNothing);
    await tapText(tester, 'Sign out');
    await pumpAsync(tester);

    expect(find.text('Sign in to your account'), findsOneWidget);
    expect(find.text('How can we help?'), findsNothing);
    expect(find.text('No active call'), findsNothing);
  });

  testWidgets('a driver who signs back in keeps the user trip clock', (
    WidgetTester tester,
  ) async {
    final started = DateTime.now().subtract(const Duration(seconds: 20));
    final session = testSession(withCall: false);
    session.api.portalCall = EmergencyCall(
      requestId: 'req-1',
      status: 'ASSIGNED',
      pickupAddress: 'Clifton Block 5',
      emergencyDescription: 'Accident',
      peopleCount: 2,
      callerPhone: '+92 300 0000000',
      hospitalName: null,
      hospitalAddress: null,
      assignedDriverId: 'drv-1',
      ambulanceLatitude: 24.86,
      ambulanceLongitude: 67.05,
      pickupLatitude: 24.81,
      pickupLongitude: 67.03,
      updatedAt: started,
    );
    final user = EmergencyRequestState(
      emergencyService: session.api,
      socketService: SilentSocketService(),
      demoUserId: 'user-1',
    );
    user.beginCallerLeg(
      EmergencyRequestResult(
        requestId: 'req-1',
        status: 'ASSIGNED',
        assignedAmbulance: const AmbulanceAssignment(
          id: 'amb-1',
          label: 'A-01',
          latitude: 24.86,
          longitude: 67.05,
        ),
        consideredNearest: null,
        pickupLatitude: 24.81,
        pickupLongitude: 67.03,
        updatedAt: started,
      ),
    );

    session.state.chooseDriverAmbulance(session.api.ambulances.first);
    await tester.pump();
    await tester.pump();

    expect(session.state.routeStartedAt, started);
    expect(user.routeStartedAt, started);
    expect(
      session.state.routeProgress(),
      closeTo(user.routeProgress(), 0.02),
    );
    expect(session.state.routeProgress(), greaterThan(0.2));

    session.state.signOutDriver();
    expect(session.state.routeStartedAt, isNull);

    session.state.chooseDriverAmbulance(session.api.ambulances.first);
    await tester.pump();
    await tester.pump();

    expect(session.state.routeStartedAt, started);
    expect(
      session.state.routeProgress(),
      closeTo(user.routeProgress(), 0.02),
    );
    session.state.dispose();
    user.dispose();
  });

  testWidgets('driver registration does not ask which ambulance', (
    WidgetTester tester,
  ) async {
    final session = testSession(withCall: false);
    await reachSignIn(tester, session.state);
    await tester.tap(find.text('Create account'));
    await tester.pump();
    await tester.tap(find.text('Register as Driver'));
    await tester.pump();
    await tester.enterText(find.widgetWithText(TextField, 'Name'), 'Zain Ali');
    await tester.enterText(
      find.widgetWithText(TextField, 'Phone number'),
      '0333 1234567',
    );
    await tester.enterText(
      find.widgetWithText(TextField, 'Ambulance number'),
      'A-08',
    );
    await tester.tap(find.text('Continue'));
    await pumpAsync(tester);
    await tester.tap(find.text('VERIFY'));
    await pumpAsync(tester);

    expect(find.text('How can we help?'), findsNothing);
    expect(find.text('Sign out'), findsOneWidget);
    expect(session.state.driverId, 'drv-new');
    expect(find.text('Choose your ambulance'), findsNothing);
    expect(find.text('Which ambulance are you driving?'), findsNothing);
  });

  testWidgets('Hassan Ali opens his driver page', (WidgetTester tester) async {
    final session = testSession(withCall: false);
    addHassanAli(session.api);
    await reachSignIn(tester, session.state);
    await submitStaffName(tester, 'Sign in as driver', 'Hassan Ali');

    expect(find.text('Verify phone'), findsOneWidget);
    await tapText(tester, 'VERIFY');
    await pumpAsync(tester);

    expect(find.text('No active call'), findsOneWidget);
    expect(find.text('Choose your ambulance'), findsNothing);
  });

  testWidgets('a driver name matches without matching capitals', (
    WidgetTester tester,
  ) async {
    final session = testSession(withCall: false);
    session.api.ambulances.add(
      const AmbulanceRow(
        id: 'amb-7',
        label: 'A-07',
        status: 'BUSY',
        driverId: 'drv-7',
        driverName: 'Fahad Iqbal',
      ),
    );
    await reachSignIn(tester, session.state);
    await submitStaffName(tester, 'Sign in as driver', 'fahad iqbal');

    expect(find.text('Verify phone'), findsOneWidget);
    expect(
      find.text('Nobody was found with that name or number.'),
      findsNothing,
    );
  });

  testWidgets('a provider name matches without matching capitals', (
    WidgetTester tester,
  ) async {
    final session = testSession();
    await reachSignIn(tester, session.state);
    await submitStaffName(tester, 'Sign in as provider', 'karachi plumbers');

    expect(find.text('Verify phone'), findsOneWidget);
    expect(
      find.text('Nobody was found with that name or number.'),
      findsNothing,
    );
  });

  testWidgets('a partial provider name on sign in asks if this is you', (
    WidgetTester tester,
  ) async {
    final session = testSession();
    const match = ProviderRow(
      id: 'prov-raja',
      name: 'raja circuitry and electrical works',
      status: 'ONLINE',
      rating: 0,
      inspectionFee: 0,
      specialisationId: 'spec-electrician',
      specialisationName: 'Electrician',
      phone: '0315 6767679',
      cnic: '42201 xxxxxxxx',
    );
    session.api.nameMatches = [match];
    await reachSignIn(tester, session.state);
    await submitStaffName(tester, 'Sign in as provider', 'raja');

    expect(find.text('Is this you?'), findsOneWidget);
    expect(find.text('raja circuitry and electrical works'), findsOneWidget);
    expect(find.text('CNIC 42201 xxxxxxxx'), findsOneWidget);
    expect(find.text('Create account'), findsNothing);
    expect(session.api.providerInserts, 0);

    await tapText(tester, 'raja circuitry and electrical works');
    expect(find.text('Verify phone'), findsOneWidget);
    await tapText(tester, 'VERIFY');
    await pumpAsync(tester);
    expect(find.text('Provider dashboard'), findsOneWidget);
  });

  testWidgets('Hassan Ali phone opens his driver page', (
    WidgetTester tester,
  ) async {
    final session = testSession(withCall: false);
    addHassanAli(session.api);
    await reachSignIn(tester, session.state);
    await submitStaffName(tester, 'Sign in as driver', '+92 301 1234567');

    expect(find.text('Verify phone'), findsOneWidget);
    await tapText(tester, 'VERIFY');
    await pumpAsync(tester);

    expect(find.text('No active call'), findsOneWidget);
    expect(find.text('Choose your ambulance'), findsNothing);
  });

  testWidgets('an unknown staff name stays on the name page', (
    WidgetTester tester,
  ) async {
    final session = testSession(withCall: false);
    await reachSignIn(tester, session.state);
    await submitStaffName(tester, 'Sign in as driver', 'Nobody');

    expect(
      find.text('Nobody was found with that name or number.'),
      findsOneWidget,
    );
    expect(find.text('Name or phone number'), findsOneWidget);
    expect(find.text('Verify phone'), findsNothing);
    expect(find.text('Choose your ambulance'), findsNothing);
  });

  testWidgets('a caller name matches without matching capitals', (
    WidgetTester tester,
  ) async {
    final session = testSession(withCall: false);
    await reachSignIn(tester, session.state);
    await submitCallerName(tester, 'hal jordan');

    expect(find.text('Verify phone'), findsOneWidget);
    expect(
      find.text(
        'Nobody was found with that name or number. Type the name you registered with, or your phone number.',
      ),
      findsNothing,
    );
  });

  testWidgets('an unknown caller name stays on the sign-in page', (
    WidgetTester tester,
  ) async {
    final session = testSession(withCall: false);
    await reachSignIn(tester, session.state);
    await submitCallerName(tester, 'Nobody');

    expect(
      find.text(
        'Nobody was found with that name or number. Type the name you registered with, or your phone number.',
      ),
      findsOneWidget,
    );
    expect(find.text('Verify phone'), findsNothing);
  });

  testWidgets('a driver picks a live ambulance and moves a call to drop-off', (
    WidgetTester tester,
  ) async {
    final session = testSession();
    await reachSignIn(tester, session.state);
    await submitStaffName(tester, 'Sign in as driver', 'Sara Khan');
    await tapText(tester, 'VERIFY');
    await pumpAsync(tester);

    expect(find.text('Choose your ambulance'), findsNothing);
    expect(find.text('Which ambulance are you driving?'), findsNothing);

    expect(find.text('Pickup'), findsOneWidget);
    expect(find.text('BUSY'), findsOneWidget);
    expect(find.text('Clifton Block 5'), findsOneWidget);
    expect(find.text('2 people still waiting'), findsOneWidget);
    expect(find.text('Accident'), findsOneWidget);
    expect(find.text('I am burnt'), findsOneWidget);
    expect(find.text('Caller +92 300 0000000'), findsOneWidget);
    expect(find.text('Chest pain, caller +92 300 1234567'), findsNothing);
    expect(find.text('Indus Hospital, Korangi Crossing'), findsNothing);
    expect(find.text('Picked up'), findsOneWidget);
    expect(find.text('Mark as unavailable'), findsOneWidget);
    expect(find.text('Mark as available'), findsNothing);

    await tester.tap(find.text('Picked up'));
    await pumpAsync(tester);

    expect(find.text('To hospital'), findsOneWidget);
    expect(find.text('Parklane Hospital, Clifton, Karachi'), findsOneWidget);
    expect(find.text('Patient is on board'), findsOneWidget);
    expect(find.text('Reached the hospital'), findsOneWidget);
    expect(find.text('Mark as unavailable'), findsOneWidget);
    expect(find.text('Mark as available'), findsNothing);

    await tester.tap(find.text('Reached the hospital'));
    await pumpAsync(tester);

    expect(find.text('Drop-off'), findsOneWidget);
    expect(find.text('Swipe to confirm'), findsOneWidget);

    await tester.drag(
      find.byKey(const Key('arrival-swipe')),
      const Offset(800, 0),
    );
    await pumpAsync(tester);

    expect(find.text('Patient dropped off'), findsOneWidget);
    expect(find.text('This ambulance is free again.'), findsOneWidget);
  });

  testWidgets('a driver with no call does not see the old pickup lines', (
    WidgetTester tester,
  ) async {
    final session = testSession(withCall: false);
    await reachSignIn(tester, session.state);
    await submitStaffName(tester, 'Sign in as driver', 'Sara Khan');
    await tapText(tester, 'VERIFY');
    await pumpAsync(tester);

    expect(find.text('No active call'), findsOneWidget);
    expect(find.text('No call on this ambulance.'), findsOneWidget);
    expect(find.text('DHA Phase 5, Street 12, Near XYZ Mall'), findsNothing);
    expect(find.text('Picked up'), findsNothing);
    expect(find.text('FREE'), findsOneWidget);
    expect(find.text('Mark as unavailable'), findsOneWidget);
    expect(session.state.requestId, isNull);

    await tester.ensureVisible(find.text('Mark as unavailable'));
    await tester.pump();
    await tester.tap(find.text('Mark as unavailable'));
    await tester.pump();

    expect(find.text('UNAVAILABLE'), findsOneWidget);
    expect(find.text('Mark as available'), findsOneWidget);
    expect(find.text('Mark as unavailable'), findsNothing);

    await tester.tap(find.text('Mark as available'));
    await tester.pump();

    expect(find.text('FREE'), findsOneWidget);
    expect(find.text('Mark as unavailable'), findsOneWidget);
    expect(find.text('Mark as available'), findsNothing);
  });

  testWidgets('refresh keeps a free driver free', (WidgetTester tester) async {
    final session = testSession(withCall: false);
    await reachDriverCall(tester, session.state);

    expect(find.text('FREE'), findsOneWidget);
    session.api.portalStatus = 'UNAVAILABLE';
    await tapText(tester, 'Refresh');
    await pumpAsync(tester);

    expect(find.text('FREE'), findsOneWidget);
    expect(find.text('UNAVAILABLE'), findsNothing);
    expect(find.text('Mark as unavailable'), findsOneWidget);
  });

  testWidgets('the dispatcher marking an ambulance unavailable shows on the phone', (
    WidgetTester tester,
  ) async {
    final socket = SilentSocketService();
    final api = FakeEmergencyService();
    final state = EmergencyRequestState(
      emergencyService: api,
      socketService: socket,
      demoUserId: 'user-1',
    );
    addTearDown(state.dispose);

    state.chooseDriverAmbulance(api.ambulances.first);
    await tester.pump();
    await tester.pump();
    expect(state.driverAmbulanceStatus, 'FREE');

    socket.driverAmbulanceListener!('amb-1', 'UNAVAILABLE');
    expect(state.driverAmbulanceStatus, 'UNAVAILABLE');

    socket.driverAmbulanceListener!('amb-1', 'FREE');
    expect(state.driverAmbulanceStatus, 'FREE');
  });

  testWidgets('an offered driver accepts and gets the call', (
    WidgetTester tester,
  ) async {
    final session = testSession(withCall: false);
    await reachDriverCall(tester, session.state);
    expect(find.text('No call on this ambulance.'), findsOneWidget);
    expect(find.text('Accept'), findsNothing);

    session.socket.driverOfferListener!(offeredCall);
    await tester.pump();

    expect(find.byKey(const Key('driver-offer-card')), findsOneWidget);
    expect(find.text('Incoming call'), findsNothing);
    expect(find.text('Caller'), findsOneWidget);
    expect(find.text('2'), findsOneWidget);
    expect(find.text('Accident'), findsOneWidget);
    expect(find.text('ETA unavailable'), findsOneWidget);
    expect(find.text('2 people still waiting'), findsNothing);
    expect(find.text('Caller +92 300 0000000'), findsNothing);
    expect(find.text('No call on this ambulance.'), findsNothing);
    expect(find.text('FREE'), findsOneWidget);
    expect(find.text('Refresh'), findsOneWidget);
    expect(find.text('Sign out'), findsOneWidget);
    expect(find.text('Decline'), findsOneWidget);
    expect(
      tester.getCenter(find.text('Decline')).dx,
      lessThan(tester.getCenter(find.text('Accept')).dx),
    );
    expect(find.text('ETA'), findsNothing);
    expect(find.text('Distance'), findsNothing);
    expect(find.byIcon(Icons.schedule_rounded), findsOneWidget);
    expect(find.byIcon(Icons.route_rounded), findsNothing);
    expect(
      find.byWidgetPredicate(
        (widget) => widget is Text && (widget.data ?? '').contains('·'),
      ),
      findsNothing,
    );

    await tester.pumpAndSettle();
    final card = find.byKey(const Key('driver-offer-card'));
    final map = find.byKey(const Key('driver-trip-map'));
    expect(tester.getSize(map).height, 190);
    expect(
      tester.getRect(card).bottom,
      lessThanOrEqualTo(tester.getTopLeft(map).dy + 1),
    );
    expect(
      tester.getTopLeft(card).dy,
      lessThan(tester.getTopLeft(map).dy),
    );
    expect(tester.widget<Opacity>(map).opacity, 0.4);
    expect(
      tester.widget<Opacity>(
        find.ancestor(of: find.text('FREE'), matching: find.byType(Opacity)).first,
      ).opacity,
      0.4,
    );
    expect(
      tester.widget<Opacity>(
        find.ancestor(of: find.text('A-01').first, matching: find.byType(Opacity)).first,
      ).opacity,
      0.4,
    );
    for(final layer in tester.widgetList<Opacity>(
      find.ancestor(of: card, matching: find.byType(Opacity)),
    )) {
      expect(layer.opacity, 1);
    }

    expect(find.text('Clifton Block 5'), findsNothing);
    await tapText(tester, 'Location');
    await tester.pumpAndSettle();
    expect(find.text('Clifton Block 5'), findsOneWidget);
    expect(find.text('N/A'), findsNothing);
    await tapText(tester, 'Notes');
    await tester.pumpAndSettle();
    expect(find.text('N/A'), findsOneWidget);

    await tapText(tester, 'Accept');
    await pumpAsync(tester);

    expect(find.text('Pickup'), findsOneWidget);
    expect(find.text('Picked up'), findsOneWidget);
    expect(find.text('BUSY'), findsOneWidget);
    expect(find.text('Accept'), findsNothing);

    await tester.pumpWidget(const SizedBox.shrink());
    session.state.dispose();
  });

  testWidgets('an offered driver without a road route sees the straight-line distance', (
    WidgetTester tester,
  ) async {
    final session = testSession(withCall: false);
    await reachDriverCall(tester, session.state);
    session.state.driverAmbulanceLat = 24.80;
    session.state.driverAmbulanceLng = 67.03;

    session.socket.driverOfferListener!(
      const EmergencyCall(
        requestId: 'req-2',
        status: 'QUEUED',
        pickupAddress: 'Clifton Block 5',
        emergencyDescription: 'Cardiac',
        peopleCount: 5,
        callerPhone: '+92 300 0000000',
        callerName: 'Hal Jordan',
        hospitalName: null,
        hospitalAddress: null,
        assignedDriverId: null,
        pickupLatitude: 24.81,
        pickupLongitude: 67.03,
        additionalDetails: 'Second floor, gate 2',
      ),
    );
    await tester.pump();

    expect(find.text('Hal Jordan'), findsOneWidget);
    expect(find.text('4+'), findsOneWidget);
    expect(find.text('Cardiac'), findsOneWidget);
    expect(find.text('ETA unavailable'), findsOneWidget);
    expect(find.text('1.1 km'), findsOneWidget);
    expect(find.byIcon(Icons.route_rounded), findsOneWidget);
    expect(find.text('ETA'), findsNothing);
    expect(find.text('Distance'), findsNothing);
    await tapText(tester, 'Notes');
    await tester.pumpAndSettle();
    expect(find.text('Second floor, gate 2'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    session.state.dispose();
  });

  testWidgets('an offered driver with reduced motion sees the card at full size at once', (
    WidgetTester tester,
  ) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    final session = testSession(withCall: false);
    await reachDriverCall(tester, session.state);

    session.socket.driverOfferListener!(offeredCall);
    await tester.pump();

    final entrance = tester.widget<Transform>(
      find.byKey(const Key('driver-offer-entrance')),
    );
    expect(entrance.transform.getMaxScaleOnAxis(), 1);
    expect(
      tester.widget<Opacity>(
        find.ancestor(
          of: find.byKey(const Key('driver-offer-entrance')),
          matching: find.byType(Opacity),
        ).first,
      ).opacity,
      1,
    );

    await tester.pumpWidget(const SizedBox.shrink());
    session.state.dispose();
  });

  test('an offered driver card reads kilometres and minutes from a road route', () {
    final estimate = parseRoadEstimate(
      '{"routes":[{"distance":3440.2,"duration":742.6}]}',
    );
    expect(estimate!.km, closeTo(3.44, 0.001));
    expect(estimate.minutes, 12);
    expect(
      parseRoadEstimate('{"routes":[{"distance":120,"duration":20}]}')!.minutes,
      1,
    );
    expect(parseRoadEstimate('{"routes":[]}'), isNull);
  });

  testWidgets('an offered driver is told when the call was taken', (
    WidgetTester tester,
  ) async {
    final session = testSession(withCall: false);
    await reachDriverCall(tester, session.state);

    session.socket.driverOfferListener!(offeredCall);
    await tester.pump();
    session.socket.driverTakenListener!('req-1');
    await tester.pump();

    expect(find.text('The call was taken.'), findsOneWidget);
    expect(find.text('No active call'), findsOneWidget);
    expect(find.text('Accept'), findsNothing);

    session.socket.driverOfferListener!(offeredCall);
    await tester.pump();
    expect(find.text('The call was taken.'), findsNothing);
    session.api.acceptError = const ApiException(
      'The call was taken.',
      statusCode: 409,
    );
    await tapText(tester, 'Accept');
    await pumpAsync(tester);

    expect(find.text('The call was taken.'), findsOneWidget);
    expect(find.text('Accept'), findsNothing);
    expect(find.text('FREE'), findsOneWidget);
  });

  testWidgets('a driver who declines an offer goes back to no call', (
    WidgetTester tester,
  ) async {
    final session = testSession(withCall: false);
    await reachDriverCall(tester, session.state);

    session.socket.driverOfferListener!(offeredCall);
    await tester.pump();
    await tapText(tester, 'Decline');
    await pumpAsync(tester);

    expect(find.text('No active call'), findsOneWidget);
    expect(find.text('No call on this ambulance.'), findsOneWidget);
    expect(find.text('Accept'), findsNothing);
    expect(session.api.declineCalls, 1);
  });

  testWidgets('a driver on a call cancels, then confirms, mark as unavailable', (
    WidgetTester tester,
  ) async {
    final session = testSession();
    await reachDriverCall(tester, session.state);

    await tapText(tester, 'Mark as unavailable');
    await tester.pumpAndSettle();
    expect(find.text('Mark this ambulance unavailable?'), findsOneWidget);
    expect(
      find.text(
        'This ambulance becomes unavailable and the nearest free ambulance takes this call.',
      ),
      findsOneWidget,
    );

    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(session.api.reassignCalls, 0);
    expect(find.text('BUSY'), findsOneWidget);
    expect(find.text('Pickup'), findsOneWidget);

    await tapText(tester, 'Mark as unavailable');
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(TextButton, 'Mark as unavailable'));
    await tester.pumpAndSettle();

    expect(session.api.reassignCalls, 1);
    expect(session.api.reassignLat, isNull);
    expect(session.api.reassignLng, isNull);
    expect(find.text('UNAVAILABLE'), findsOneWidget);
    expect(find.text('No active call'), findsOneWidget);
    expect(session.state.driverCall, isNull);
    expect(find.text('Mark as available'), findsOneWidget);
  });

  testWidgets('mark as unavailable sends the ambulance location when known', (
    WidgetTester tester,
  ) async {
    final session = testSession();
    session.api.ambulances[0] = const AmbulanceRow(
      id: 'amb-1',
      label: 'A-01',
      status: 'BUSY',
      driverId: 'drv-1',
      driverName: 'Sara Khan',
      latitude: 24.86,
      longitude: 67.0,
    );
    await reachDriverCall(tester, session.state);

    await tapText(tester, 'Mark as unavailable');
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(TextButton, 'Mark as unavailable'));
    await tester.pumpAndSettle();

    expect(session.api.reassignLat, 24.86);
    expect(session.api.reassignLng, 67.0);
  });

  for(final failure in [
    (
      code: 404,
      message:
          'This call is no longer assigned to your ambulance. Tap Refresh to see your current call.',
    ),
    (
      code: 409,
      message:
          'This call can no longer be handed over. Tap Refresh to see its current status.',
    ),
  ]) {
    testWidgets('a ${failure.code} keeps the call and shows a readable message', (
      WidgetTester tester,
    ) async {
      final session = testSession();
      session.api.reassignError = ApiException(
        'Server said no.',
        statusCode: failure.code,
      );
      await reachDriverCall(tester, session.state);

      await tapText(tester, 'Mark as unavailable');
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(TextButton, 'Mark as unavailable'));
      await tester.pumpAndSettle();

      expect(session.api.reassignCalls, 1);
      expect(find.text('BUSY'), findsOneWidget);
      expect(find.text('Pickup'), findsOneWidget);
      expect(session.state.driverCall, isNotNull);
      expect(find.text(failure.message), findsOneWidget);
    });
  }

  testWidgets('home has no tracking carousel without an open booking', (tester) async {
    final session = await homeWithBookings(tester, (_) {});

    expect(session.state.currentScreen, EmergencyScreen.home);
    expect(find.text('How can we help?'), findsOneWidget);
    expect(find.text('Emergency help'), findsOneWidget);
    expect(find.text('Find a service provider'), findsOneWidget);
    expect(find.byKey(const Key('home-tracking')), findsNothing);
    expect(find.byKey(const ValueKey('tracking-dot-0')), findsNothing);
  });

  testWidgets('the newest booking is the first card and a swipe shows the older one', (tester) async {
    final now = DateTime.now();
    await homeWithBookings(tester, (session) {
      addTrackedCall(
        session,
        trackedCall('amb-old', status: 'QUEUED'),
        now.subtract(const Duration(minutes: 10)),
      );
      addTrackedJob(session, trackedJob('job-new'), now.subtract(const Duration(minutes: 1)));
    });
    expect(find.text('How can we help?'), findsOneWidget);
    expect(find.text('Emergency help'), findsOneWidget);
    expect(find.text('Find a service provider'), findsOneWidget);
    await tester.ensureVisible(find.byKey(const Key('home-tracking')));
    await tester.pump();

    final worker = tester.widget<Material>(find.byKey(const ValueKey('tracking-card-job-new')));
    expect(worker.color, const Color(0xFF00594F));
    expect(inCard('job-new', 'Waiting for a worker'), findsOneWidget);
    expect(tester.widget<Text>(find.text('Waiting for a worker')).style?.color, Colors.white);
    for(final heading in ['Worker Name', 'Job Type', 'ETA', 'Worker Phone']) {
      expect(inCard('job-new', heading), findsOneWidget);
    }
    for(final slot in [1, 2, 3]) {
      expect(slotValue(tester, 'job-new', slot), '');
    }
    expect(dotColor(tester, 0), Colors.white);
    expect(dotColor(tester, 1), Colors.transparent);

    await swipeTracking(tester);

    final ambulance = tester.widget<Material>(find.byKey(const ValueKey('tracking-card-amb-old')));
    expect(ambulance.color, const Color(0xFFA6051A));
    expect(inCard('amb-old', 'Waiting for a driver'), findsOneWidget);
    expect(tester.widget<Text>(find.text('Waiting for a driver')).style?.color, Colors.white);
    for(final heading in ['Driver name', 'Amb label', 'ETA', 'Driver Phone']) {
      expect(inCard('amb-old', heading), findsOneWidget);
    }
    for(final slot in [1, 2, 3]) {
      expect(slotValue(tester, 'amb-old', slot), '');
    }
    expect(dotColor(tester, 0), Colors.transparent);
    expect(dotColor(tester, 1), Colors.white);
  });

  testWidgets('each ambulance card keeps its own countdown and the hospital leg shows the hospital', (tester) async {
    final now = DateTime.now();
    await homeWithBookings(tester, (session) {
      addTrackedCall(
        session,
        trackedCall(
          'amb-coming',
          assignment: const AmbulanceAssignment(
            id: 'amb-1',
            label: 'A-01',
            driverName: 'Sara Khan',
            driverPhone: '+92 300 1111111',
          ),
          updatedAt: now,
        ),
        now,
      );
      addTrackedCall(
        session,
        trackedCall(
          'amb-here',
          assignment: const AmbulanceAssignment(
            id: 'amb-2',
            label: 'A-02',
            driverName: 'Hassan Ali',
            driverPhone: '+92 301 1234567',
          ),
          updatedAt: now.subtract(const Duration(seconds: 60)),
        ),
        now.subtract(const Duration(minutes: 1)),
      );
      addTrackedCall(
        session,
        trackedCall(
          'amb-hospital',
          status: 'PICKED_UP',
          assignment: const AmbulanceAssignment(
            id: 'amb-3',
            label: 'A-03',
            driverName: 'Bilal Khan',
            driverPhone: '+92 302 7654321',
          ),
          hospitalName: 'South City Hospital',
        ),
        now.subtract(const Duration(minutes: 2)),
      );
    });
    await tester.ensureVisible(find.byKey(const Key('home-tracking')));
    await tester.pump();

    expect(slotValue(tester, 'amb-coming', 0), 'Sara Khan');
    expect(slotValue(tester, 'amb-coming', 1), 'A-01');
    expect(slotValue(tester, 'amb-coming', 2), matches(RegExp(r'^Here in 1[45] seconds$')));
    expect(slotValue(tester, 'amb-coming', 3), '+92 300 1111111');
    expect(inCard('amb-coming', 'Driver Phone'), findsOneWidget);

    await swipeTracking(tester);
    expect(slotValue(tester, 'amb-here', 0), 'Hassan Ali');
    expect(slotValue(tester, 'amb-here', 2), 'At your location');
    expect(slotValue(tester, 'amb-here', 3), '+92 301 1234567');

    await swipeTracking(tester);
    expect(slotValue(tester, 'amb-hospital', 1), 'A-03');
    expect(slotValue(tester, 'amb-hospital', 2), 'Going to the hospital');
    expect(slotValue(tester, 'amb-hospital', 3), 'South City Hospital');
    expect(inCard('amb-hospital', 'Driver Phone'), findsNothing);
    expect(find.text('+92 302 7654321'), findsNothing);
  });

  testWidgets('an assigned worker card shows ETA unavailable', (tester) async {
    await homeWithBookings(tester, (session) {
      addTrackedJob(session, trackedJob('job-on', status: 'ACCEPTED'), DateTime.now());
    });
    await tester.ensureVisible(find.byKey(const Key('home-tracking')));
    await tester.pump();

    expect(slotValue(tester, 'job-on', 0), 'Karachi Plumbers');
    expect(slotValue(tester, 'job-on', 1), 'Plumber');
    expect(slotValue(tester, 'job-on', 2), 'ETA unavailable');
    expect(slotValue(tester, 'job-on', 3), '+92 321 5550000');
    expect(tester.widget<Text>(find.text('ETA unavailable')).style?.color, Colors.white);
    expect(find.byKey(const ValueKey('tracking-dot-0')), findsNothing);
  });

  testWidgets('a tap opens that booking and Back returns to the same carousel', (tester) async {
    final now = DateTime.now();
    final session = await homeWithBookings(tester, (session) {
      addTrackedCall(
        session,
        trackedCall(
          'amb-coming',
          assignment: const AmbulanceAssignment(
            id: 'amb-1',
            label: 'A-01',
            driverName: 'Sara Khan',
            driverPhone: '+92 300 1111111',
          ),
          updatedAt: now,
        ),
        now,
      );
      addTrackedJob(session, trackedJob('job-wait'), now.subtract(const Duration(minutes: 1)));
    });
    await tester.ensureVisible(find.byKey(const Key('home-tracking')));
    await tester.pump();

    await tester.tap(find.text('+92 300 1111111'));
    await pumpAsync(tester);
    expect(session.state.currentScreen, EmergencyScreen.emergencyAssigned);
    expect(session.state.requestId, 'amb-coming');
    expect(find.text('Help assigned'), findsOneWidget);

    await tester.tap(find.byTooltip('Back'));
    await pumpAsync(tester);
    expect(session.state.currentScreen, EmergencyScreen.home);
    expect(session.state.requestId, isNull);
    expect(find.byKey(const ValueKey('tracking-card-amb-coming')), findsOneWidget);

    await tester.ensureVisible(find.byKey(const Key('home-tracking')));
    await tester.pump();
    await swipeTracking(tester);
    await tester.tap(find.byKey(const ValueKey('tracking-card-job-wait')));
    await pumpAsync(tester);
    expect(session.state.currentScreen, EmergencyScreen.domesticJob);
    expect(session.state.domesticBooking?.requestId, 'job-wait');

    await tapText(tester, 'Home');
    await pumpAsync(tester);
    expect(session.state.domesticBooking, isNull);
    expect(find.byKey(const ValueKey('tracking-dot-1')), findsOneWidget);
  });

  testWidgets('a second booking from home leaves the first one in the carousel', (tester) async {
    final session = await homeWithBookings(tester, (session) {
      addTrackedJob(
        session,
        trackedJob('job-first'),
        DateTime.now().subtract(const Duration(minutes: 5)),
      );
    });
    expect(find.byKey(const ValueKey('tracking-card-job-first')), findsOneWidget);

    await tapText(tester, 'Emergency help');
    await tapText(tester, 'Ambulance');
    session.state.setTestAmbulanceRequest(
      latitude: 24.8138,
      longitude: 67.0300,
      address: 'Clifton Block 5',
      incident: 'Accident',
      people: 2,
    );
    await tester.pump();
    await tapText(tester, 'CONTINUE');
    session.state.goTo(EmergencyScreen.emergencyDetails);
    await tester.pump();
    await tapText(tester, 'CONTINUE NOW');
    session.api.scriptedEmergencyResult = const EmergencyRequestResult(
      requestId: 'amb-second',
      status: 'QUEUED',
      assignedAmbulance: null,
      consideredNearest: null,
      searching: true,
    );
    await tapText(tester, 'REQUEST NOW');
    await pumpAsync(tester);
    expect(session.state.currentScreen, EmergencyScreen.emergencySearch);

    await tester.tap(find.byTooltip('Back'));
    await pumpAsync(tester);
    expect(session.state.currentScreen, EmergencyScreen.home);
    await tester.ensureVisible(find.byKey(const Key('home-tracking')));
    await tester.pump();
    expect(inCard('amb-second', 'Waiting for a driver'), findsOneWidget);
    expect(find.byKey(const ValueKey('tracking-dot-1')), findsOneWidget);

    await swipeTracking(tester);
    expect(inCard('job-first', 'Waiting for a worker'), findsOneWidget);
  });

  test('callerMessageFrom reads only the caller message', () {
    expect(
      callerMessageFrom({'callerMessage': 'Your ambulance has changed to A-02.'}),
      'Your ambulance has changed to A-02.',
    );
    expect(
      callerMessageFrom({'callerMessage': 'A replacement ambulance is being found.'}),
      'A replacement ambulance is being found.',
    );
    expect(callerMessageFrom({'callerMessage': '   '}), isNull);
    expect(callerMessageFrom({'requestId': 'req-1', 'status': 'ASSIGNED'}), isNull);
    expect(callerMessageFrom('Your ambulance has changed to A-02.'), isNull);
    expect(callerMessageFrom(null), isNull);
  });

  testWidgets('the caller sees the ambulance update on every trip screen', (
    WidgetTester tester,
  ) async {
    final session = testSession(withCall: false);
    session.state.result = const EmergencyRequestResult(
      requestId: 'req-1',
      status: 'ASSIGNED',
      assignedAmbulance: AmbulanceAssignment(id: 'amb-1', label: 'A-01'),
      consideredNearest: null,
    );
    await tester.pumpWidget(MyApp(requestState: session.state));
    session.state.receiveCallerMessage('Your ambulance has changed to A-02.');

    for(final screen in [
      EmergencyScreen.emergencyAssigned,
      EmergencyScreen.emergencyEnRoute,
      EmergencyScreen.emergencyApproaching,
      EmergencyScreen.emergencyArrived,
    ]) {
      session.state.goTo(screen);
      await tester.pump();
      expect(find.text('Ambulance update'), findsOneWidget);
      expect(find.text('Your ambulance has changed to A-02.'), findsOneWidget);
    }

    expect(find.text('You are on your way'), findsOneWidget);
    expect(find.text('RETURN TO HOME'), findsNothing);
    expect(find.text('BACK TO HOME'), findsNothing);

    session.state.goTo(EmergencyScreen.emergencyComplete);
    await tester.pump();
    expect(find.text('Request complete'), findsWidgets);
    await tapText(tester, 'BACK TO HOME');

    expect(find.text('How can we help?'), findsOneWidget);
    expect(session.state.callerMessage, isNull);
  });

  for(final replaced in [true, false]) {
    testWidgets(
      replaced
          ? 'about driver shows the replacement ambulance'
          : 'about driver keeps the old ambulance when none is sent',
      (WidgetTester tester) async {
        final session = testSession(withCall: false);
        session.state.result = const EmergencyRequestResult(
          requestId: 'req-1',
          status: 'ASSIGNED',
          assignedAmbulance: AmbulanceAssignment(
            id: 'amb-2',
            label: 'A-02',
            driverName: 'Hassan Ali',
            driverPhone: '+92 301 1234567',
          ),
          consideredNearest: null,
        );
        session.state.remainingSeconds = 0;
        session.state.goTo(EmergencyScreen.emergencyApproaching);
        await tester.pumpWidget(MyApp(requestState: session.state));

        final payload = <String, dynamic>{
          'requestId': 'req-1',
          'status': 'EN_ROUTE',
          'reassignmentStatus': 'ASSIGNED',
          'callerMessage': 'Your ambulance has changed to A-05.',
          if(replaced)
            'assignedAmbulance': {'id': 'new-ambulance-id', 'label': 'A-05'},
        };
        session.state.receiveCallerMessage(
          callerMessageFrom(payload)!,
          assignment: reassignedAmbulanceFrom(payload),
        );
        await tester.pump();

        expect(find.text('Your ambulance has changed to A-05.'), findsOneWidget);
        await tapText(tester, 'About driver');

        if(replaced) {
          expect(find.text('Ambulance: A-05'), findsOneWidget);
          expect(find.text('Driver: N/A'), findsOneWidget);
          expect(find.text('Phone: N/A'), findsOneWidget);
        }
        else {
          expect(find.text('Ambulance: A-02'), findsOneWidget);
          expect(find.text('Driver: Hassan Ali'), findsOneWidget);
          expect(find.text('Phone: +92 301 1234567'), findsOneWidget);
        }
      },
    );
  }

  testWidgets('a new user reaches home and can still open ambulance', (
    WidgetTester tester,
  ) async {
    final session = testSession(withCall: false);
    await reachSignIn(tester, session.state);
    await tester.tap(find.text('Create account'));
    await tester.pump();
    await tester.tap(find.text('Register as User'));
    await tester.pump();

    expect(find.text('Ambulance number'), findsNothing);

    await tester.enterText(find.widgetWithText(TextField, 'Name'), 'Ibad Khan');
    await tester.enterText(
      find.widgetWithText(TextField, 'Phone number'),
      '0332 6767679',
    );
    await tester.tap(find.text('Continue'));
    await tester.pump();
    await tester.pump();
    await tester.tap(find.text('VERIFY'));
    await tester.pump();

    expect(find.text('How can we help?'), findsOneWidget);
    expect(find.text('Driver portal'), findsNothing);
    expect(find.text('Home'), findsOneWidget);
    expect(find.text('Profile'), findsOneWidget);

    await tester.tap(find.text('Emergency help'));
    await tester.pump();
    expect(find.text('Ambulance'), findsOneWidget);

    await tester.tap(find.text('Home'));
    await tester.pump();

    final iconTheme = tester
        .widget<NavigationBarTheme>(
          find.ancestor(
            of: find.byType(NavigationBar),
            matching: find.byType(NavigationBarTheme),
          ),
        )
        .data
        .iconTheme;
    expect(
      iconTheme?.resolve({WidgetState.selected})?.color,
      AppColors.blue,
    );
    expect(
      iconTheme?.resolve({})?.color,
      AppColors.ink,
    );

    await tester.tap(find.text('Profile'));
    await tester.pump();

    expect(find.text('Ibad Khan'), findsOneWidget);
    expect(find.text('Hal Jordan'), findsNothing);
    expect(find.byIcon(Icons.person), findsNWidgets(2));
    expect(find.text('Saved addresses'), findsOneWidget);
    expect(find.text('Language'), findsOneWidget);
    expect(find.text('English'), findsOneWidget);
    expect(find.text('Notification settings'), findsNothing);
    expect(find.text('Language · English'), findsNothing);
    expect(find.text('Driver portal'), findsNothing);
    expect(find.text('Switch to provider mode'), findsNothing);
    expect(find.text('Dispatcher demo'), findsNothing);
    expect(find.text('Admin demo'), findsNothing);

    await tester.tap(find.text('Saved addresses'));
    await tester.pump();
    expect(find.text('Saved addresses'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    session.state.dispose();
    final reopened = testSession(withCall: false);
    await tester.pumpWidget(MyApp(requestState: reopened.state));
    await pumpAsync(tester);
    expect(find.text('How can we help?'), findsOneWidget);
    expect(reopened.state.signedInUserId, 'user-new');
  });

  testWidgets('a missing demo user id does not post a domestic booking', (
    WidgetTester tester,
  ) async {
    final session = testSession(demoUserId: '');
    session.api.callers
      ..clear()
      ..add(
        const CallerRow(
          id: '',
          name: 'Hal Jordan',
          phone: '+92 300 0000001',
        ),
      );
    await reachHome(tester, session.state);
    await tapText(tester, 'Services');
    await tapText(tester, 'Plumber');
    await pumpAsync(tester);
    await tapText(tester, 'Karachi Plumbers');
    await tapText(tester, 'Book plumber');
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Describe your service problem'),
      'Kitchen sink leak',
    );
    await tester.pump();
    await tapText(tester, 'Continue');
    session.state.setDomesticPin(
      latitude: 24.8138,
      longitude: 67.0300,
      address: 'Clifton Block 5',
    );
    await tester.pump();
    await tapText(tester, 'Continue');
    await tapText(tester, 'Continue');
    await tapText(tester, 'Confirm');
    await pumpAsync(tester);

    expect(
      find.textContaining('The demo user id is missing'),
      findsOneWidget,
    );
    expect(session.api.domesticPosts, 0);
    expect(find.text('Finding a plumber'), findsNothing);
  });

  testWidgets('a saved home drops the provider pin', (
    WidgetTester tester,
  ) async {
    final session = testSession();
    await openProviderLocation(tester, session.state);
    await tapText(tester, 'Use my current location');
    expect(
      find.text('Set a location from the home address first.'),
      findsOneWidget,
    );
    expect(find.text('Where should we send the provider?'), findsOneWidget);
    expect(session.state.domesticPinLatitude, isNull);

    SharedPreferences.setMockInitialValues({
      'homePlaces:user-demo':
          '[{"address":"Clifton Block 5","latitude":24.8138,"longitude":67.03}]',
      'homeChosen:user-demo': 'Clifton Block 5',
    });
    final saved = testSession();
    await openProviderLocation(tester, saved.state);
    await pumpAsync(tester);
    await tapText(tester, 'Use my current location');
    expect(saved.state.domesticPinLatitude, 24.8138);
    expect(saved.state.domesticPinLongitude, 67.03);
    expect(saved.state.domesticAddress, 'Clifton Block 5');
    expect(
      find.text('Set a location from the home address first.'),
      findsNothing,
    );
  });

  testWidgets('electrician and carpenter issues stay on their own screens', (
    WidgetTester tester,
  ) async {
    final session = testSession();
    await reachHome(tester, session.state);
    await tapText(tester, 'Services');

    expect(find.text('What do you need fixed?'), findsOneWidget);
    expect(find.text('AC technician'), findsNothing);
    expect(find.text('Mechanic'), findsNothing);
    expect(find.text('Painter'), findsNothing);

    await tapText(tester, 'Electrician');
    await pumpAsync(tester);
    expect(find.text('AC repair'), findsOneWidget);
    expect(find.text('Motor work'), findsOneWidget);
    expect(find.text('Generator work'), findsOneWidget);
    expect(find.text('Other'), findsOneWidget);
    expect(find.text('Cabinet work'), findsNothing);

    await tester.tap(find.byTooltip('Back'));
    await tester.pump();
    await tapText(tester, 'Carpenter');
    await pumpAsync(tester);
    expect(find.text('Cabinet work'), findsOneWidget);
    expect(find.text('Door work'), findsOneWidget);
    expect(find.text('Kitchen work'), findsOneWidget);
    expect(find.text('Floor work'), findsOneWidget);
    expect(find.text('AC repair'), findsNothing);
    expect(find.text('AC technician'), findsNothing);
  });

  testWidgets('the electrician filter starts with both trades', (
    WidgetTester tester,
  ) async {
    final session = testSession();
    session.api.providers.addAll([
      const ProviderRow(
        id: 'prov-elec',
        name: 'Kashif electric wala',
        status: 'ONLINE',
        rating: 4.8,
        inspectionFee: 2500,
        specialisationId: 'spec-elec',
        specialisationName: 'Electrician',
      ),
      const ProviderRow(
        id: 'prov-ac',
        name: 'muzammil ac repairs',
        status: 'ONLINE',
        rating: 4.8,
        inspectionFee: 2500,
        specialisationId: 'spec-ac',
        specialisationName: 'AC Technician',
      ),
    ]);
    await reachHome(tester, session.state);
    await tapText(tester, 'Services');
    await tapText(tester, 'Electrician');
    await pumpAsync(tester);

    expect(find.text('Kashif electric wala'), findsOneWidget);
    expect(find.text('muzammil ac repairs'), findsOneWidget);

    await tapText(tester, 'Filter');
    expect(find.text('Done'), findsOneWidget);
    await tester.tap(find.text('Electrician').last);
    await tester.pump();
    expect(find.text('muzammil ac repairs'), findsOneWidget);
    await tapText(tester, 'Done');
    await tester.pumpAndSettle();
    expect(find.text('Kashif electric wala'), findsOneWidget);
    expect(find.text('muzammil ac repairs'), findsNothing);

    await tapText(tester, 'Filter');
    await tester.tap(find.text('Electrician').last);
    await tester.tap(find.text('AC technician').last);
    await tester.pump();
    await tapText(tester, 'Done');
    await tester.pumpAndSettle();
    expect(find.text('Kashif electric wala'), findsNothing);
    expect(find.text('muzammil ac repairs'), findsOneWidget);

    await tapText(tester, 'Filter');
    await tester.tap(find.text('Electrician').last);
    await tester.pump();
    await tapText(tester, 'Done');
    await tester.pumpAndSettle();
    expect(find.text('Kashif electric wala'), findsOneWidget);
    expect(find.text('muzammil ac repairs'), findsOneWidget);
  });

  for(final trade in ['Plumber', 'Electrician', 'Carpenter']) {
    testWidgets('$trade card shows road distance beside the rating', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(340, 800);
      tester.platformDispatcher.textScaleFactorTestValue = 1.6;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final requests = <Uri>[];
      final session = testSession(providerDistanceGet: (uri) async {
        requests.add(uri);
        return distanceTable([2350.4]);
      });
      session.api.providers
        ..clear()
        ..add(sortProvider('Road test worker', trade: trade, latitude: 24.88));
      await reachHome(tester, session.state);
      await tapText(tester, 'Services');
      await tapText(tester, trade);
      expect(find.text('Distance unavailable'), findsOneWidget);
      expect(requests, isEmpty);

      await session.state.saveHomePlace(
        address: 'Home pin', latitude: 24.8, longitude: 67.04,
      );
      await tester.pumpAndSettle();
      final rating = find.text('4.4');
      final distance = find.text('2.35 km away');
      expect(distance, findsOneWidget);
      expect(tester.getTopLeft(distance).dx, greaterThan(tester.getTopRight(rating).dx));
      expect(tester.getCenter(distance).dy, closeTo(tester.getCenter(rating).dy, 1));
      expect(find.text('Clifton Block 5'), findsOneWidget);
      expect(find.text('Inspection fee: Rs. 500'), findsOneWidget);
      expect(requests.single.path, '/table/v1/driving/67.04,24.8;67.03,24.88');
      expect(requests.single.queryParameters, {
        'sources': '0', 'destinations': '1', 'annotations': 'distance',
      });

      await tapText(tester, 'Sort');
      await tester.pumpAndSettle();
      expect(find.text('Sort by rating, highest to lowest'), findsOneWidget);
      expect(find.text('Sort by distance, nearest to farthest'), findsOneWidget);
      expect(find.byTooltip('Ascending'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('Sort uses the two fixed orders, preserves ties and works with Filter', (tester) async {
    final requests = <Uri>[];
    final session = testSession(providerDistanceGet: (uri) async {
      requests.add(uri);
      return distanceTable([2354, null, 2351, 2354]);
    });
    final workers = [
      sortProvider('Missing pin', trade: 'Electrician', rating: 2),
      sortProvider('Same distance A', trade: 'Electrician', latitude: 24.87),
      sortProvider('No road', trade: 'Electrician', latitude: 24.86, rating: 3),
      sortProvider('Nearest AC', trade: 'AC Technician', latitude: 24.85, rating: 5),
      sortProvider('Same distance B', trade: 'Electrician', latitude: 24.84),
    ];
    session.api.providers
      ..clear()
      ..addAll(workers);
    await reachHome(tester, session.state);
    await session.state.saveHomePlace(
      address: 'Home pin', latitude: 24.8, longitude: 67.04,
    );
    await tapText(tester, 'Services');
    await tapText(tester, 'Electrician');
    await tester.pumpAndSettle();

    List<String?> cardOrder() => tester.widgetList<Text>(find.byWidgetPredicate(
      (widget) => widget is Text && workers.any((worker) => worker.name == widget.data),
    )).map((text) => text.data).toList();

    final original = workers.map((worker) => worker.name).toList();
    expect(cardOrder(), original);
    expect(find.text('Distance unavailable'), findsNWidgets(2));
    expect(find.text('2.35 km away'), findsNWidgets(3));

    await tapText(tester, 'Sort');
    await tester.pumpAndSettle();
    final apply = find.widgetWithText(FilledButton, 'Apply');
    expect(tester.widget<FilledButton>(apply).onPressed, isNull);
    await tapText(tester, 'Sort by distance, nearest to farthest');
    await tester.pumpAndSettle();
    expect(cardOrder(), original);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(cardOrder(), original);

    Future<void> applySort(String label) async {
      await tapText(tester, 'Sort');
      await tester.pumpAndSettle();
      await tapText(tester, label);
      await tapText(tester, 'Apply');
      await tester.pumpAndSettle();
    }

    await tapText(tester, 'Same distance A');
    await applySort('Sort by distance, nearest to farthest');
    expect(cardOrder(), ['Nearest AC', 'Same distance A', 'Same distance B', 'Missing pin', 'No road']);
    expect(session.state.chosenProvider?.name, 'Same distance A');
    expect(session.state.providerSort, (by: ProviderSortBy.distance, ascending: true));
    await applySort('Sort by rating, highest to lowest');
    expect(cardOrder(), ['Nearest AC', 'Same distance A', 'Same distance B', 'No road', 'Missing pin']);
    expect(session.state.providerSort, (by: ProviderSortBy.rating, ascending: false));

    await tapText(tester, 'Filter');
    await tester.pumpAndSettle();
    await tester.tap(find.descendant(
      of: find.byType(Dialog),
      matching: find.text('Electrician'),
    ));
    await tester.pump();
    await tapText(tester, 'Done');
    await tester.pumpAndSettle();
    expect(cardOrder(), ['Same distance A', 'Same distance B', 'No road', 'Missing pin']);
    expect(requests, hasLength(1));
    await tapText(tester, 'Book electrician');
    expect(session.state.currentScreen, EmergencyScreen.serviceDescription);
  });

  testWidgets('provider sort survives restart and is scoped to the caller', (tester) async {
    final first = testSession();
    await reachHome(tester, first.state);
    await first.state.applyProviderSort(ProviderSortBy.rating);
    await tester.pumpWidget(const SizedBox());
    first.state.dispose();

    final next = testSession();
    next.api.callers.add(const CallerRow(id: 'user-2', name: 'Diana Prince', phone: '03000000002'));
    for(final trade in ['Plumber', 'Carpenter']) {
      next.api.providers.addAll([
        sortProvider('$trade low rating', trade: trade, rating: 2),
        sortProvider('$trade high rating', trade: trade, rating: 5),
      ]);
    }
    await tester.pumpWidget(MyApp(requestState: next.state));
    await pumpAsync(tester);
    await tapText(tester, 'Services');
    for(final trade in ['Plumber', 'Carpenter']) {
      await tapText(tester, trade);
      await tester.pumpAndSettle();
      expect(next.state.providersForTrade.first.name, '$trade high rating');
      await tester.tap(find.byTooltip('Back'));
      await tester.pumpAndSettle();
    }
    next.state.signOutCaller();
    await pumpAsync(tester);
    await submitCallerName(tester, 'Diana Prince');
    await tapText(tester, 'VERIFY');
    await tapText(tester, 'Services');
    await tapText(tester, 'Carpenter');
    await tester.pumpAndSettle();
    expect(next.state.providerSort, isNull);
    expect(next.state.providersForTrade.first.name, 'Carpenter low rating');
  });

  testWidgets('an older opposite sort opens in the only remaining direction', (tester) async {
    SharedPreferences.setMockInitialValues({
      'providerSort:user-demo': 'rating:asc',
    });
    final ratingSession = testSession();
    ratingSession.api.providers
      ..clear()
      ..addAll([
        sortProvider('Low rating', trade: 'Plumber', rating: 2),
        sortProvider('High rating', trade: 'Plumber', rating: 5),
      ]);
    await reachHome(tester, ratingSession.state);
    await tapText(tester, 'Services');
    await tapText(tester, 'Plumber');
    await tester.pumpAndSettle();
    expect(ratingSession.state.providerSort, (by: ProviderSortBy.rating, ascending: false));
    expect(ratingSession.state.providersForTrade.first.name, 'High rating');

    await tester.pumpWidget(const SizedBox());
    ratingSession.state.dispose();
    SharedPreferences.setMockInitialValues({
      'providerSort:user-demo': 'distance:desc',
    });
    final distanceSession = testSession(providerDistanceGet: (_) async {
      return distanceTable([900, 200]);
    });
    distanceSession.api.providers
      ..clear()
      ..addAll([
        sortProvider('Far worker', trade: 'Plumber', latitude: 24.9),
        sortProvider('Near worker', trade: 'Plumber', latitude: 24.81),
      ]);
    await reachHome(tester, distanceSession.state);
    await distanceSession.state.saveHomePlace(
      address: 'Home pin', latitude: 24.8, longitude: 67.04,
    );
    await tapText(tester, 'Services');
    await tapText(tester, 'Plumber');
    await tester.pumpAndSettle();
    expect(distanceSession.state.providerSort, (by: ProviderSortBy.distance, ascending: true));
    expect(distanceSession.state.providersForTrade.first.name, 'Near worker');
  });

  testWidgets('changing Home discards a road distance that is still pending', (tester) async {
    final oldResponse = Completer<http.Response>();
    final requests = <Uri>[];
    final session = testSession(providerDistanceGet: (uri) {
      requests.add(uri);
      return requests.length == 1 ? oldResponse.future : Future.value(distanceTable([4200]));
    });
    session.api.providers
      ..clear()
      ..add(sortProvider('Road test worker', trade: 'Plumber', latitude: 24.88));
    await reachHome(tester, session.state);
    await session.state.saveHomePlace(
      address: 'First pin', latitude: 24.8, longitude: 67.04,
    );
    await tapText(tester, 'Services');
    await tapText(tester, 'Plumber');
    expect(requests, hasLength(1));
    await session.state.selectHomePlace(
      (address: 'Second pin', latitude: 24.9, longitude: 67.05),
    );
    oldResponse.complete(distanceTable([1000]));
    await pumpAsync(tester);
    expect(find.text('1.00 km away'), findsNothing);
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(requests.last.path, '/table/v1/driving/67.05,24.9;67.03,24.88');
    expect(requests, hasLength(2));
    expect(find.text('4.20 km away'), findsOneWidget);
  });

  testWidgets('a point with no road segment does not hide other road distances', (tester) async {
    final requests = <Uri>[];
    final session = testSession(providerDistanceGet: (uri) async {
      requests.add(uri);
      if(uri.path.endsWith(';67.03,24.89') || uri.queryParameters['destinations'] == '1;2') {
        return http.Response('{"code":"NoSegment"}', 400);
      }
      return distanceTable([1000]);
    });
    session.api.providers
      ..clear()
      ..addAll([
        sortProvider('Road test worker', trade: 'Plumber', latitude: 24.88),
        sortProvider('Off the road worker', trade: 'Plumber', latitude: 24.89),
      ]);
    await reachHome(tester, session.state);
    await session.state.saveHomePlace(
      address: 'Home pin', latitude: 24.8, longitude: 67.04,
    );
    await tapText(tester, 'Services');
    await tapText(tester, 'Plumber');
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(requests, hasLength(3));
    expect(find.text('1.00 km away'), findsOneWidget);
    expect(find.text('Distance unavailable'), findsOneWidget);
  });

  testWidgets('worker can retry the same presence QR without a duplicate submission', (tester) async {
    final session = testSession();
    await reachHome(tester, session.state);
    session.api.jobs.add(presenceTestJob);
    session.state.providerJobs = [presenceTestJob];
    session.state.activeJobId = presenceTestJob.requestId;
    session.state.goTo(EmergencyScreen.providerScan);
    await pumpAsync(tester);

    const capture = BarcodeCapture(barcodes: [
      Barcode(format: BarcodeFormat.code128, rawValue: 'unrelated barcode'),
      Barcode(format: BarcodeFormat.qrCode, rawValue: 'presence-dom-1'),
    ]);
    final scanner = tester.widget<MobileScanner>(find.byType(MobileScanner));
    session.api.presenceScanError = const ApiException(
      'Both phones need to be at the job', statusCode: 409,
    );
    scanner.onDetect!(capture);
    scanner.onDetect!(capture);
    await pumpAsync(tester);
    expect(session.api.scannedCodes, ['presence-dom-1']);
    expect(find.text('Both phones need to be at the job'), findsOneWidget);
    scanner.onDetect!(capture);
    expect(session.api.scannedCodes, hasLength(1));
    await tapText(tester, 'Try again');
    session.api.presenceScanError = null;
    scanner.onDetect!(capture);
    scanner.onDetect!(capture);
    await pumpAsync(tester);
    expect(session.api.scannedCodes, ['presence-dom-1', 'presence-dom-1']);
    expect(find.text('Payment received'), findsOneWidget);
  });

  testWidgets('presence QR expires on resume and can be regenerated after a failed request', (tester) async {
    final session = testSession();
    await reachHome(tester, session.state);
    session.api.presenceCodeLifetime = const Duration(seconds: 2);
    session.state.domesticBooking = presenceTestJob;
    session.state.domesticJob = DomesticJob.presence;
    session.state.goTo(EmergencyScreen.domesticJob);
    await tester.pumpAndSettle();

    final qr = find.byType(QrImageView);
    final countdown = find.text('The qr code will expire in:').hitTestable();
    final regenerate = find.text('Generate new QR code').hitTestable();
    expect(find.text('Hold this up for the worker to scan.'), findsOneWidget);
    expect(find.text('Test User'), findsOneWidget);
    expect(qr, findsOneWidget);
    expect(countdown, findsOneWidget);
    expect(regenerate, findsNothing);
    final qrBeforeExpiry = tester.getRect(qr);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.runAsync(() => Future<void>.delayed(const Duration(seconds: 2)));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await pumpAsync(tester);
    expect(countdown, findsNothing);
    expect(regenerate, findsOneWidget);
    expect(tester.getRect(qr), qrBeforeExpiry);
    expect(tester.getSize(find.widgetWithText(FilledButton, 'Generate new QR code')).width, qrBeforeExpiry.width);
    expect(session.api.presenceCodeCalls, 1);

    session.api.presenceCodeError = const ApiException('Could not generate a code.');
    await tester.tap(regenerate);
    await pumpAsync(tester);
    expect(find.text('Could not generate a code.'), findsOneWidget);
    expect(countdown, findsNothing);
    expect(qr, findsOneWidget);

    session.api.presenceCodeError = null;
    session.api.presenceCodeLifetime = const Duration(seconds: 30);
    await tester.tap(regenerate);
    await pumpAsync(tester);
    expect(session.api.presenceCodeCalls, 3);
    expect(countdown, findsOneWidget);
    expect(find.text('30s').hitTestable(), findsOneWidget);
    expect(regenerate, findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('screenshots are blocked only while the presence QR page is open', (tester) async {
    final calls = <Object?>[];
    const channel = MethodChannel('com.madadplus/screen_secure');
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call.arguments);
      return null;
    });
    addTearDown(() {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
    });

    final session = testSession();
    await reachHome(tester, session.state);
    expect(calls, isEmpty);

    session.state.domesticBooking = presenceTestJob;
    session.state.domesticJob = DomesticJob.presence;
    session.state.goTo(EmergencyScreen.domesticJob);
    await tester.pumpAndSettle();
    expect(find.text('Hold this up for the worker to scan.'), findsOneWidget);
    expect(calls, [true]);

    await tester.tap(find.byTooltip('Back'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 2));
    await tester.pump();
    expect(find.text('Hold this up for the worker to scan.'), findsNothing);
    expect(calls, [true, false]);
  });

  testWidgets('a user books a plumber and accepts the repair total', (
    WidgetTester tester,
  ) async {
    final session = testSession();
    await reachHome(tester, session.state);
    await tapText(tester, 'Services');
    await tapText(tester, 'Plumber');
    await pumpAsync(tester);
    await tapText(tester, 'Karachi Plumbers');
    await tapText(tester, 'Book plumber');
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Describe your service problem'),
      'Kitchen sink leak',
    );
    await tester.pump();
    await tapText(tester, 'Continue');
    expect(find.text('Where should we send the provider?'), findsOneWidget);
    expect(find.text('Find my location'), findsOneWidget);
    expect(find.text('Show on map'), findsOneWidget);
    expect(find.widgetWithText(TextField, 'Address'), findsOneWidget);
    await tapText(tester, 'Continue');
    expect(find.text('Where should we send the provider?'), findsOneWidget);
    session.state.setDomesticPin(
      latitude: 24.8138,
      longitude: 67.0300,
      address: 'Clifton Block 5',
    );
    await tester.pump();
    await tapText(tester, 'Continue');
    await tapText(tester, 'Continue');

    expect(find.text('Confirm your request'), findsOneWidget);
    expect(find.text('Plumber'), findsOneWidget);
    expect(
      find.text('Pipe leak\nClifton Block 5\nBook now'),
      findsOneWidget,
    );
    expect(find.textContaining('Rs. 500'), findsOneWidget);

    await tapText(tester, 'Confirm');
    await pumpAsync(tester);
    expect(find.text('Finding a plumber'), findsOneWidget);
    expect(find.text('Cancel request'), findsOneWidget);
    expect(session.api.domesticPosts, 1);
    expect(find.text('Hal Jordan'), findsNothing);
    expect(find.textContaining('18 min'), findsNothing);

    await tester.pumpWidget(const SizedBox());
    await (await SharedPreferences.getInstance()).remove('mobileSession');
    final providerSession = EmergencyRequestState(
      emergencyService: session.api,
      socketService: SilentSocketService(relay: session.api),
      demoUserId: 'user-1',
    );
    await reachSignIn(tester, providerSession);
    await submitStaffName(tester, 'Sign in as provider', 'Karachi Plumbers');
    await tapText(tester, 'VERIFY');
    await pumpAsync(tester);
    await tapText(tester, 'Incoming requests');
    expect(find.text('Pipe leak'), findsOneWidget);
    expect(find.text('Clifton Block 5'), findsOneWidget);
    expect(find.text('Water leak\nKitchen sink leak'), findsOneWidget);
    providerSession.openJob('dom-1');
    await tester.pump();
    expect(find.text('Customer: Test User'), findsOneWidget);
    expect(find.text('Customer: Hal Jordan'), findsNothing);

    await tapText(tester, 'Accept job');
    await pumpAsync(tester);
    await confirmArrival(tester);
    expect(find.text('Payment Receipt'), findsOneWidget);

    await fillPart(tester, 0, 'Pipe joint', '2000');
    expect(find.text('Accept'), findsNothing);
    expect(find.text('Refuse'), findsNothing);

    await tapText(tester, 'Submit');
    await pumpAsync(tester);
    expect(find.text('Waiting for the customer.'), findsOneWidget);
    expect(find.text('Pipe joint'), findsOneWidget);
    expect(find.text('Service charges'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(find.text('Accept'), findsNothing);
    expect(find.text('Refuse'), findsNothing);
    expect(find.byType(TextField), findsNothing);

    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(MyApp(requestState: session.state));
    await tester.pump();
    expect(find.text('Pipe leak'), findsOneWidget);
    expect(find.text('Pipe joint'), findsOneWidget);
    expect(find.text('Service charges'), findsOneWidget);
    expect(find.text('Inspection charges'), findsOneWidget);
    expect(find.text('Rs. 2500'), findsOneWidget);
    expect(find.text('Accept'), findsOneWidget);
    expect(find.text('Refuse'), findsOneWidget);
    expect(find.text('Payment Receipt'), findsNothing);
    expect(find.byType(TextField), findsNothing);

    await tapText(tester, 'Accept');
    await pumpAsync(tester);

    expect(find.text('Job underway.'), findsOneWidget);
    expect(session.state.amountOwed, 'Amount owed: Rs. 2500');
    expect(session.state.requestId, isNull);
    expect(session.state.isRequesting, isFalse);

    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(MyApp(requestState: providerSession));
    await tester.pump();
    expect(find.text('Job accepted'), findsOneWidget);
    expect(find.text('Address'), findsNothing);
    await tapText(tester, 'Start job');
    await tapText(tester, 'Complete job');
    expect(find.text('Scan QR code'), findsOneWidget);
    expect(find.text('You were paid Rs. 2500'), findsNothing);
    expect(find.text('Payment received'), findsNothing);

    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(MyApp(requestState: session.state));
    await pumpAsync(tester);
    expect(find.text('Hold this up for the worker to scan.'), findsOneWidget);
    expect(find.text('Test User'), findsOneWidget);
    expect(find.byType(QrImageView), findsOneWidget);
    expect(find.text('How was Karachi Plumbers?'), findsNothing);

    for(final listener in List.of(session.api.listeners)) {
      listener(session.api.jobs.single, 'domestic.work_finished');
    }
    await tester.pumpAndSettle();
    expect(find.text('How was Karachi Plumbers?'), findsOneWidget);

    await tester.tap(find.byTooltip('Rate 5 stars'));
    await tester.pump();
    await tapText(tester, 'Submit rating');
    expect(find.text('How can we help?'), findsOneWidget);
    expect(session.state.chosenProvider?.rating, 4.8);

    await tapText(tester, 'Requests');
    expect(find.text('No emergency request yet.'), findsOneWidget);
    await tapText(tester, 'Domestic');
    await tester.pumpAndSettle();
    expect(find.text('Plumber'), findsOneWidget);
    expect(find.text('Completed'), findsOneWidget);
    expect(find.text('Pipe leak'), findsOneWidget);
    expect(find.text('Water leak'), findsOneWidget);
    expect(find.text('Kitchen sink leak'), findsOneWidget);
    expect(find.text('Clifton Block 5'), findsOneWidget);
    expect(find.text('Amount owed'), findsOneWidget);
    expect(find.text('Rs. 2500'), findsOneWidget);
    expect(find.text('No domestic request yet.'), findsNothing);

    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(MyApp(requestState: providerSession));
    await tester.pump();
    expect(find.text('Payment received'), findsOneWidget);
    expect(find.text('You were paid Rs. 2500'), findsOneWidget);
    expect(find.text('From Test User'), findsOneWidget);
    expect(find.text('Provider dashboard'), findsNothing);
    await tapText(tester, 'Back to home');
    expect(find.text('Provider dashboard'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(find.text('Amount owed: Rs. 2500'), findsNothing);
    expect(find.text('Accept'), findsNothing);
    expect(find.text('FINISHED'), findsOneWidget);
    expect(
      find.text('Accepted · Pipe leak · Water leak · Kitchen sink leak'),
      findsNothing,
    );

    final finishedType = tester.widget<Text>(find.text('Pipe leak'));
    final finishedNote = tester.widget<Text>(
      find.text('Water leak\nKitchen sink leak'),
    );
    expect(finishedType.style?.fontWeight, FontWeight.w600);
    expect(finishedNote.style?.fontWeight, FontWeight.w400);
    expect(finishedNote.style?.height, 1.5);
    expect(finishedNote.style?.fontFamily, finishedType.style?.fontFamily);
    expect(finishedNote.style?.fontSize, finishedType.style?.fontSize);
    await tapText(tester, 'Pipe leak');
    expect(find.text('Finished job'), findsOneWidget);
    expect(find.text('Pipe leak\nWater leak\nKitchen sink leak'), findsOneWidget);
    expect(find.text('Price: Rs. 2500'), findsOneWidget);
    expect(find.text('Start job'), findsNothing);
    expect(find.text('Navigate to customer'), findsNothing);
    expect(find.text('Upload photos'), findsNothing);

    await tester.tap(find.byTooltip('Back'));
    await tester.pump();
    expect(find.text('Provider dashboard'), findsOneWidget);
  });

  testWidgets('a busy provider can accept a booking window but cannot start the second job', (
    WidgetTester tester,
  ) async {
    final session = testSession();
    session.api.seedJobs([
      session.api.booking(
        requestId: 'job-1',
        description: 'Pipe leak',
        address: 'Clifton',
      ),
      session.api.booking(
        requestId: 'job-2',
        description: 'Tap install',
        address: 'Gulshan-e-Iqbal',
      ),
    ]);
    await reachSignIn(tester, session.state);
    await tapText(tester, 'Sign in as provider');
    await tester.tap(find.byTooltip('Back'));
    await tester.pump();

    expect(find.text('Sign in to your account'), findsOneWidget);

    await submitStaffName(tester, 'Sign in as provider', 'Karachi Plumbers');
    await tapText(tester, 'VERIFY');
    await pumpAsync(tester);

    expect(find.text('Provider dashboard'), findsOneWidget);
    expect(find.text('Select a provider to test.'), findsNothing);
    expect(find.text('Demo: act as a provider'), findsNothing);
    expect(find.text('What work do you do?'), findsNothing);
    expect(find.text('Available'), findsOneWidget);
    expect(find.text('Incoming requests'), findsOneWidget);
    expect(find.text('2'), findsOneWidget);

    session.state.openJob('job-1');
    await tester.pump();
    expect(find.text('Customer: Test User'), findsOneWidget);

    await tapText(tester, 'Accept job');
    await pumpAsync(tester);
    expect(find.text('Arrived'), findsOneWidget);
    expect(find.text('Start job'), findsNothing);
    expect(session.state.providerDuty, ProviderDuty.onJob);

    await tester.tap(find.byTooltip('Back'));
    await tester.pump();
    expect(find.text('On a job'), findsOneWidget);
    expect(find.text("TODAY'S JOBS"), findsNothing);
    expect(find.text('FINISHED'), findsOneWidget);
    expect(find.text('Today'), findsOneWidget);
    expect(find.text('No finished jobs.'), findsOneWidget);
    expect(find.text('Ongoing'), findsNothing);

    session.state.openJob('job-2');
    await tester.pump();
    await tapText(tester, 'Accept job');
    expect(session.state.activeJobId, 'job-1');
    await tapText(tester, 'Scheduled');
    expect(find.text('Tap install'), findsOneWidget);
    expect(tester.widget<ElevatedButton>(find.widgetWithText(ElevatedButton, 'Start job')).onPressed, isNull);
    await tester.tap(find.byTooltip('Back'));
    await tester.pump();
    await tapText(tester, 'Resume current job');
    expect(find.text('Arrived'), findsOneWidget);
  });

  testWidgets('the incoming requests count follows arrivals and cancels', (
    WidgetTester tester,
  ) async {
    final api = FakeEmergencyService();
    final notifier = RecordingNotifier();
    final state = EmergencyRequestState(
      emergencyService: api,
      socketService: SilentSocketService(relay: api),
      providerNotifier: notifier,
      demoUserId: 'user-1',
    );
    api.seedJobs([
      api.booking(requestId: 'job-1', description: 'Pipe leak', address: 'Clifton'),
      api.booking(
        requestId: 'job-2',
        description: 'Tap install · Kitchen tap',
        address: 'Gulshan-e-Iqbal',
      ),
    ]);
    void emit(DomesticBooking booking) {
      for(final listener in List.of(api.listeners)) {
        listener(booking);
      }
    }

    await reachSignIn(tester, state);
    await submitStaffName(tester, 'Sign in as provider', 'Karachi Plumbers');
    await tapText(tester, 'VERIFY');
    await pumpAsync(tester);

    expect(notifier.started, 1);
    expect(find.text('Incoming requests'), findsOneWidget);
    expect(find.text('2'), findsOneWidget);
    expect(notifier.banners, 0);

    emit(api.booking(requestId: 'job-3', description: 'Fan', address: 'DHA'));
    await tester.pump();
    expect(find.text('3'), findsOneWidget);
    expect(notifier.banners, 1);

    await tapText(tester, 'Incoming requests');
    expect(state.currentScreen, EmergencyScreen.providerIncoming);
    expect(find.text('Accept'), findsNWidgets(3));
    expect(find.text('Decline'), findsNWidgets(3));
    expect(find.text('Tap install'), findsOneWidget);
    expect(find.text('Gulshan-e-Iqbal'), findsOneWidget);
    expect(find.text('Kitchen tap'), findsOneWidget);

    state.declineIncomingJob('job-1');
    await pumpAsync(tester);
    expect(api.cancelCalls, 1);
    expect(state.currentScreen, EmergencyScreen.providerIncoming);
    expect(find.text('Pipe leak'), findsNothing);
    expect(state.incomingJobs.length, 2);

    emit(api.booking(requestId: 'job-4', description: 'Wire', address: 'Defence'));
    await tester.pump();
    expect(find.text('Accept'), findsNWidgets(3));
    expect(notifier.banners, 1);

    emit(
      api.booking(
        requestId: 'job-1',
        description: 'Pipe leak',
        address: 'Clifton',
        status: 'CANCELLED',
      ),
    );
    await tester.pump();
    expect(find.text('Accept'), findsNWidgets(3));

    await tester.tap(find.byTooltip('Back'));
    await tester.pump();
    expect(find.text('Provider dashboard'), findsOneWidget);
    expect(find.text('3'), findsOneWidget);

    notifier.tap?.call();
    await tester.pump();
    expect(state.currentScreen, EmergencyScreen.providerIncoming);
  });

  testWidgets('cancelling a pending request tells the server', (
    WidgetTester tester,
  ) async {
    final session = testSession();
    await reachHome(tester, session.state);
    await tapText(tester, 'Services');
    await tapText(tester, 'Plumber');
    await pumpAsync(tester);
    await tapText(tester, 'Karachi Plumbers');
    await tapText(tester, 'Book plumber');
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Describe your service problem'),
      'Kitchen sink leak',
    );
    await tester.pump();
    await tapText(tester, 'Continue');
    session.state.setDomesticPin(
      latitude: 24.8138,
      longitude: 67.0300,
      address: 'Clifton Block 5',
    );
    await tester.pump();
    await tapText(tester, 'Continue');
    await tapText(tester, 'Continue');
    await tapText(tester, 'Confirm');
    await pumpAsync(tester);
    expect(find.text('Finding a plumber'), findsOneWidget);

    await tapText(tester, 'Cancel request');
    await pumpAsync(tester);
    expect(session.api.cancelCalls, 1);
    expect(session.api.jobs.single.status, 'CANCELLED');
  });

  testWidgets('a provider decline sends the caller back to services', (
    WidgetTester tester,
  ) async {
    final session = testSession();
    await reachHome(tester, session.state);
    await tapText(tester, 'Services');
    await tapText(tester, 'Plumber');
    await pumpAsync(tester);
    await tapText(tester, 'Karachi Plumbers');
    await tapText(tester, 'Book plumber');
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Describe your service problem'),
      'Kitchen sink leak',
    );
    await tester.pump();
    await tapText(tester, 'Continue');
    session.state.setDomesticPin(
      latitude: 24.8138,
      longitude: 67.0300,
      address: 'Clifton Block 5',
    );
    await tester.pump();
    await tapText(tester, 'Continue');
    await tapText(tester, 'Continue');
    await tapText(tester, 'Confirm');
    await pumpAsync(tester);
    expect(find.text('Finding a plumber'), findsOneWidget);

    final declined = session.api.booking(
      requestId: 'dom-1',
      description: 'Pipe leak',
      address: 'Clifton Block 5',
      status: 'CANCELLED',
    );
    for(final listener in List.of(session.api.listeners)) {
      listener(declined);
    }
    await tester.pump();

    expect(session.state.currentScreen, EmergencyScreen.services);
    expect(find.text('What do you need fixed?'), findsOneWidget);
  });

  test('domestic requests send the selected instant as UTC only when scheduled', () async {
    final selected = DateTime(2026, 11, 30, 15, 30);
    final sent = <Map<String, dynamic>>[];
    await http.runWithClient(() async {
      final service = EmergencyService();
      Future<DomesticBooking> create({DateTime? scheduledAt}) =>
          service.createDomesticRequest(
            userId: 'user-1',
            providerId: 'prov-1',
            specialisationId: 'spec-plumber',
            description: 'Other',
            address: 'Clifton Block 5',
            scheduledAt: scheduledAt,
          );
      final scheduled = await create(scheduledAt: selected);
      expect(scheduled.scheduledAt, selected.toUtc());
      expect(scheduled.scheduledAt?.isUtc, isTrue);
      expect(sent.first['scheduledAt'], selected.toUtc().toIso8601String());

      final immediate = await create();
      expect(immediate.scheduledAt, isNull);
      expect(sent.last.containsKey('scheduledAt'), isFalse);
    }, () => MockClient((request) async {
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      sent.add(body);
      return http.Response(jsonEncode({
        'requestId': 'dom-1',
        'status': 'PENDING',
        ...body,
      }), 201);
    }));
  });

  for(final note in [null, 'The floor is wet']) {
    testWidgets('the provider sees a scheduled request with note: $note', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(360, 800);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      const address = 'Faiz Centre, Tauheed Commercial, Khayaban-e-Tanzeem, Clifton Block 5, Karachi';
      const label = 'Scheduled for Mon, Nov 30 at 3:30 PM';
      final caller = testSession();
      await reachHome(tester, caller.state);
      caller.state.domesticTrade = 'Carpenter';
      caller.state.selectDomesticIssue('Other');
      caller.state.chooseProvider(caller.api.providers.single);
      caller.state.setDomesticDescription(note ?? '');
      caller.state.setDomesticPin(
        latitude: 24.8138,
        longitude: 67.0300,
        address: address,
      );
      final selected = DateTime(2026, 11, 30, 15, 30);
      caller.state.scheduleDomestic(selected);

      final prefs = await SharedPreferences.getInstance();
      await prefs.remove('mobileSession');
      final provider = EmergencyRequestState(
        emergencyService: caller.api,
        socketService: SilentSocketService(relay: caller.api),
        demoUserId: 'user-1',
      );
      await reachSignIn(tester, provider);
      await submitStaffName(tester, 'Sign in as provider', 'Karachi Plumbers');
      await tapText(tester, 'VERIFY');
      await pumpAsync(tester);
      await tapText(tester, 'Incoming requests');
      expect(find.text('No new requests.'), findsOneWidget);

      await caller.state.confirmDomestic();
      final created = caller.api.jobs.single;
      expect(created.scheduledAt, selected.toUtc());
      for(final listener in List.of(caller.api.listeners)) {
        listener(created, 'domestic.requested');
      }
      await pumpAsync(tester);

      void checkCard() {
        final schedule = find.text(label);
        expect(schedule, findsOneWidget);
        expect(tester.widget<Text>(schedule).maxLines, 1);
        expect(find.text('Other'), findsOneWidget);
        expect(find.text('Accept'), findsOneWidget);
        expect(find.text('Decline'), findsOneWidget);
        final above = find.text(note ?? address);
        expect(tester.getTopLeft(schedule).dy, greaterThan(tester.getBottomLeft(above).dy));
        expect(tester.getBottomLeft(schedule).dy,
          lessThan(tester.getTopLeft(find.text('Accept')).dy));
        expect(tester.takeException(), isNull);
      }

      checkCard();
      await provider.loadProviderJobs();
      await pumpAsync(tester);
      checkCard();
      await tester.pumpWidget(const SizedBox());
      provider.dispose();
      caller.state.dispose();

      final reopened = testSession();
      reopened.api.jobs.add(created);
      await tester.pumpWidget(MyApp(requestState: reopened.state));
      await pumpAsync(tester);
      await tapText(tester, 'Incoming requests');
      checkCard();

      await tapText(tester, 'Decline');
      await pumpAsync(tester);
      expect(find.text(label), findsNothing);
      expect(find.text('No new requests.'), findsOneWidget);
    });
  }

  testWidgets('the provider sees the local visit date after a time zone rollover', (tester) async {
    final session = testSession();
    // Pick an offset close to the opposite edge from the test device. The
    // caller enters Nov 29 or Dec 1 while the provider always sees Nov 30.
    final workerOffset = DateTime(2026, 11, 30).timeZoneOffset;
    final workerAhead = workerOffset >= Duration.zero;
    final workerTime = workerAhead
        ? DateTime(2026, 11, 30, 0, 30)
        : DateTime(2026, 11, 30, 23, 30);
    final callerOffset = workerAhead ? -12 : 14;
    final callerTime = workerTime.toUtc().add(Duration(hours: callerOffset));
    expect(callerTime.day, isNot(workerTime.day));
    final offset = workerAhead ? '-12:00' : '+14:00';
    final timestamp = callerTime.toIso8601String().replaceFirst('Z', offset);
    session.api.jobs.addAll([
      DomesticBooking.fromJson({
        'requestId': 'scheduled',
        'status': 'PENDING',
        'description': 'Other',
        'address': 'Clifton Block 5',
        'scheduledAt': timestamp,
      }),
      DomesticBooking.fromJson({
        'requestId': 'older',
        'status': 'PENDING',
        'description': 'Pipe leak',
        'address': 'Clifton Block 2',
      }),
    ]);
    await reachSignIn(tester, session.state);
    await submitStaffName(tester, 'Sign in as provider', 'Karachi Plumbers');
    await tapText(tester, 'VERIFY');
    await pumpAsync(tester);
    await tapText(tester, 'Incoming requests');
    final time = workerAhead ? '12:30 AM' : '11:30 PM';
    expect(find.text('Scheduled for Mon, Nov 30 at $time'), findsOneWidget);
    expect(find.textContaining('Scheduled for'), findsOneWidget);
    expect(find.text('Clifton Block 2'), findsOneWidget);
    expect(find.text('Accept'), findsNWidgets(2));
    expect(find.text('Decline'), findsNWidgets(2));
  });

  testWidgets('booking window picker shows a conflict and calculates the end time', (tester) async {
    final session = testSession();
    await reachHome(tester, session.state);
    session.state.chooseProvider(session.api.providers.single);
    session.state.goTo(EmergencyScreen.serviceSchedule);
    await tester.pump();
    await tapText(tester, 'Book for later');
    final today = DateTime.now();
    final tomorrow = DateTime(today.year, today.month, today.day + 1);
    if(today.month != tomorrow.month) {
      final nextMonth = find.byTooltip('Next month');
      await tester.tap(nextMonth);
      await tester.pumpAndSettle();
    }
    await tester.tap(find.descendant(
      of: find.byType(DatePickerDialog), matching: find.text('${tomorrow.day}'),
    ).first);
    await tapText(tester, 'OK');
    await tester.pumpAndSettle();

    Future<void> chooseTime() async {
      await tester.tap(find.textContaining('From:'));
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(Icons.keyboard_outlined));
      await tester.pumpAndSettle();
      final fields = find.descendant(of: find.byType(TimePickerDialog), matching: find.byType(TextField));
      await tester.enterText(fields.at(0), '9');
      await tester.enterText(fields.at(1), '25');
      await tapText(tester, 'AM');
      await tapText(tester, 'OK');
      await tester.pumpAndSettle();
    }

    session.api.windowAvailable = false;
    await chooseTime();
    expect(find.text('To: 11:25 AM'), findsOneWidget);
    expect(find.textContaining('overlaps another job'), findsOneWidget);
    expect(tester.widget<ElevatedButton>(find.widgetWithText(ElevatedButton, 'Confirm')).onPressed, isNull);
    session.api.windowAvailable = true;
    await chooseTime();
    expect(find.text('This time is available.'), findsOneWidget);
    await tapText(tester, 'Confirm');
    expect(session.state.domesticScheduledAt, DateTime(tomorrow.year, tomorrow.month, tomorrow.day, 9, 25));
  });

  testWidgets('booking window request moves to Scheduled and starts on demand', (tester) async {
    final session = testSession();
    session.api.jobs.add(session.api.booking(
      requestId: 'later', description: 'Fix pipe', address: 'Clifton',
      scheduledAt: DateTime(2027, 1, 8, 15, 30),
    ));
    await reachSignIn(tester, session.state);
    await submitStaffName(tester, 'Sign in as provider', 'Karachi Plumbers');
    await tapText(tester, 'VERIFY');
    await pumpAsync(tester);
    await tapText(tester, 'Incoming requests');
    expect(find.text('Fix pipe'), findsOneWidget);
    await tapText(tester, 'Accept');
    expect(session.state.providerDuty, ProviderDuty.available);
    expect(find.text('No new requests.'), findsOneWidget);
    await tapText(tester, 'Scheduled');
    expect(find.text('Fix pipe'), findsOneWidget);
    expect(find.text('Accept'), findsNothing);
    await session.state.loadProviderJobs();
    await tester.pump();
    expect(find.text('Fix pipe'), findsOneWidget);
    await tapText(tester, 'Start job');
    expect(session.state.currentScreen, EmergencyScreen.providerEnRoute);
    expect(session.state.providerDuty, ProviderDuty.onJob);
    session.state.goTo(EmergencyScreen.providerDashboard);
    await tester.pump();
    await tapText(tester, 'Mark available');
    expect(session.state.activeJobId, isNull);
    expect(session.state.providerDuty, ProviderDuty.available);
    expect(session.api.jobs.single.finishedAt, isNotNull);
  });

  testWidgets('accepting a request opens the usual screens', (
    WidgetTester tester,
  ) async {
    final session = testSession();
    final empty = EmergencyRequestState(
      emergencyService: session.api,
      socketService: SilentSocketService(relay: session.api),
      demoUserId: 'user-1',
    );
    await reachSignIn(tester, empty);
    await submitStaffName(tester, 'Sign in as provider', 'Karachi Plumbers');
    await tapText(tester, 'VERIFY');
    await pumpAsync(tester);
    expect(find.text('Incoming requests'), findsOneWidget);
    expect(find.text('0'), findsNothing);

    await reachHome(tester, session.state);
    await tapText(tester, 'Services');
    await tapText(tester, 'Plumber');
    await pumpAsync(tester);
    await tapText(tester, 'Karachi Plumbers');
    await tapText(tester, 'Book plumber');
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Describe your service problem'),
      'Kitchen sink leak',
    );
    await tester.pump();
    await tapText(tester, 'Continue');
    session.state.setDomesticPin(
      latitude: 24.8138,
      longitude: 67.0300,
      address: 'Clifton Block 5',
    );
    await tester.pump();
    await tapText(tester, 'Continue');
    await tapText(tester, 'Continue');
    await tapText(tester, 'Confirm');
    await pumpAsync(tester);
    expect(find.text('Finding a plumber'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    await (await SharedPreferences.getInstance()).remove('mobileSession');
    final provider = EmergencyRequestState(
      emergencyService: session.api,
      socketService: SilentSocketService(relay: session.api),
      demoUserId: 'user-1',
    );
    await reachSignIn(tester, provider);
    await submitStaffName(tester, 'Sign in as provider', 'Karachi Plumbers');
    await tapText(tester, 'VERIFY');
    await pumpAsync(tester);
    await tapText(tester, 'Incoming requests');
    await tapText(tester, 'Accept');
    await pumpAsync(tester);
    expect(find.text('Arrived'), findsOneWidget);
    expect(provider.currentScreen, EmergencyScreen.providerEnRoute);

    await tester.pumpWidget(MyApp(requestState: session.state));
    await tester.pump();
    for(final listener in List.of(session.api.listeners)) {
      listener(session.api.jobs.single);
    }
    await tester.pump();
    expect(session.state.currentScreen, EmergencyScreen.domesticJob);
    expect(find.text('Provider assigned'), findsOneWidget);
  });

  testWidgets('provider receipt keeps price focus and submits complete rows', (
    WidgetTester tester,
  ) async {
    final session = testSession();
    session.api.providers[0] = session.api.providers[0].withFee(2500);
    session.api.seedJobs([
      DomesticBooking(
        requestId: 'job-1',
        status: 'PENDING',
        description: 'Other · ac',
        address: 'Clifton',
        userName: 'Test User',
        providerName: 'Karachi Plumbers',
        providerRating: 4.6,
        inspectionFee: 2500,
        specialisationName: 'Electrician',
      ),
      DomesticBooking(
        requestId: 'job-done',
        status: 'ACCEPTED',
        description: 'Pipe leak · Kitchen sink leak',
        address: 'DHA',
        userName: 'Test User',
        providerName: 'Karachi Plumbers',
        providerRating: 4.6,
        inspectionFee: 500,
        specialisationName: 'Plumber',
        receiptStatus: 'ACCEPTED',
        receiptInspectionFee: 500,
        finalTotal: 500,
        finishedAt: DateTime.now(),
      ),
      DomesticBooking(
        requestId: 'job-declined',
        status: 'ACCEPTED',
        description: 'Fan · humming',
        address: 'DHA',
        userName: 'Test User',
        providerName: 'Karachi Plumbers',
        providerRating: 4.6,
        inspectionFee: 650,
        specialisationName: 'Electrician',
        receiptStatus: 'DECLINED',
        finalTotal: 650,
        finishedAt: DateTime.now(),
      ),
      DomesticBooking(
        requestId: 'job-undated',
        status: 'ACCEPTED',
        description: 'Wire · loose',
        address: 'DHA',
        userName: 'Test User',
        providerName: 'Karachi Plumbers',
        providerRating: 4.6,
        inspectionFee: 500,
        specialisationName: 'Electrician',
        receiptStatus: 'ACCEPTED',
      ),
    ]);
    await reachSignIn(tester, session.state);
    await submitStaffName(tester, 'Sign in as provider', 'Karachi Plumbers');
    await tapText(tester, 'VERIFY');
    await pumpAsync(tester);
    expect(find.text('Other'), findsNothing);
    expect(find.text('ac'), findsNothing);
    final finishedType = tester.widget<Text>(find.text('Pipe leak'));
    final finishedNote = tester.widget<Text>(find.text('Kitchen sink leak'));
    expect(finishedType.style?.fontWeight, FontWeight.w600);
    expect(finishedNote.style?.fontWeight, FontWeight.w400);
    expect(finishedNote.style?.height, 1.5);
    expect(finishedNote.style?.fontFamily, finishedType.style?.fontFamily);
    expect(finishedNote.style?.fontSize, finishedType.style?.fontSize);
    expect(find.text('Wire'), findsOneWidget);
    expect(find.text(fullDateLabel(DateTime.now())), findsNWidgets(3));
    expect(find.text('Accepted'), findsNothing);
    expect(find.text('Finished'), findsNWidgets(3));
    final finishedStatus = tester.widget<Text>(find.text('Finished').first);
    expect(finishedStatus.style?.color, AppColors.green);
    await tapText(tester, 'Fan');
    expect(find.text('Finished job'), findsOneWidget);
    expect(find.text('Start job'), findsNothing);
    expect(find.text('Price: Rs. 650'), findsOneWidget);
    await tester.tap(find.byTooltip('Back'));
    await tester.pump();
    final clock = find.byIcon(Icons.access_time_rounded);
    await tester.ensureVisible(clock);
    await tester.pump();
    await tester.tap(clock);
    await tester.pumpAndSettle();
    expect(
      tester.widget<IconButton>(find.byKey(const Key('finished-next-day'))).onPressed,
      isNull,
    );
    await tester.tap(find.byIcon(Icons.chevron_left_rounded));
    await tester.pump();
    expect(
      tester.widget<IconButton>(find.byKey(const Key('finished-next-day'))).onPressed,
      isNotNull,
    );
    await tapText(tester, 'OK');
    await tester.pumpAndSettle();
    final yesterday = DateTime.now().subtract(const Duration(days: 1));
    expect(find.text(finishedDayLabel(yesterday)), findsOneWidget);
    expect(find.text('Pipe leak'), findsNothing);
    expect(find.text('Fan'), findsNothing);
    expect(find.text('Wire'), findsNothing);
    expect(find.text('No finished jobs.'), findsOneWidget);
    session.state.openJob('job-1');
    await tester.pump();
    await tapText(tester, 'Accept job');
    await pumpAsync(tester);
    await confirmArrival(tester);
    expect(find.text('Payment Receipt'), findsOneWidget);
    expect(find.text('Confirm final cost'), findsOneWidget);
    expect(
      tester.widget<Text>(find.text('Payment Receipt')).style,
      Theme.of(tester.element(find.text('Payment Receipt'))).textTheme.headlineLarge,
    );
    expect(find.text('Inspection fee: Rs. 2500'), findsOneWidget);
    expect(find.text('Parts total: Rs. 0'), findsOneWidget);
    expect(find.text('Final total: Rs. 2500'), findsOneWidget);
    final components = find.widgetWithText(TextField, 'Component');
    final prices = find.widgetWithText(TextField, 'Price');
    final submit = find.widgetWithText(ElevatedButton, 'Submit');
    expect(components, findsOneWidget);
    expect(prices, findsOneWidget);
    expect(find.byTooltip('Remove row'), findsNothing);
    expect(tester.widget<ElevatedButton>(submit).onPressed, isNull);
    final feeTop = tester.getTopLeft(find.text('Inspection fee: Rs. 2500')).dy;
    final rowTop = tester.getTopLeft(components.first).dy;
    expect(feeTop < rowTop, isTrue);

    await tester.enterText(components.first, 'Capacitor');
    await tester.pump();
    await tester.showKeyboard(prices.first);
    final priceEditor = find.descendant(
      of: prices.first,
      matching: find.byType(EditableText),
    );
    tester.testTextInput.updateEditingValue(
      const TextEditingValue(
        text: '5',
        selection: TextSelection.collapsed(offset: 1),
      ),
    );
    await tester.pump();
    expect(tester.widget<ElevatedButton>(submit).onPressed, isNotNull);
    expect(tester.widget<EditableText>(priceEditor).focusNode.hasFocus, isTrue);
    expect(tester.testTextInput.isVisible, isTrue);
    expect(find.text('Parts total: Rs. 5'), findsOneWidget);

    tester.testTextInput.updateEditingValue(
      const TextEditingValue(
        text: '53',
        selection: TextSelection.collapsed(offset: 2),
      ),
    );
    await tester.pump();
    expect(tester.widget<EditableText>(priceEditor).controller.text, '53');
    expect(tester.widget<EditableText>(priceEditor).focusNode.hasFocus, isTrue);
    expect(tester.testTextInput.isVisible, isTrue);
    expect(find.text('Parts total: Rs. 53'), findsOneWidget);

    tester.testTextInput.updateEditingValue(const TextEditingValue());
    await tester.pump();
    expect(tester.widget<ElevatedButton>(submit).onPressed, isNull);
    expect(tester.widget<EditableText>(priceEditor).focusNode.hasFocus, isTrue);

    await fillPart(tester, 0, 'Capacitor', '53');
    for(var i = 0; i < 3; i++) {
      await tapText(tester, 'Add tab');
      expect(components, findsNWidgets(i + 2));
      expect(prices, findsNWidgets(i + 2));
      expect(
        tester.getSize(components.last).width,
        closeTo(tester.getSize(components.first).width, 0.01),
      );
      expect(
        tester.getSize(prices.last).width,
        closeTo(tester.getSize(prices.first).width, 0.01),
      );
    }
    expect(
      tester.getTopRight(find.byTooltip('Remove row').last).dx,
      lessThanOrEqualTo(tester.getSize(find.byType(Scaffold).last).width),
    );
    expect(
      tester.widget<TextField>(components.first).controller!.text,
      'Capacitor',
    );
    expect(tester.widget<TextField>(prices.first).controller!.text, '53');
    await tester.enterText(components.at(1), 'Name only');
    await tester.pump();
    await tester.enterText(prices.at(2), '900');
    await tester.pump();
    expect(tester.widget<ElevatedButton>(submit).onPressed, isNotNull);
    expect(find.text('Parts total: Rs. 53'), findsOneWidget);
    await fillPart(tester, 3, 'Fan', '250');
    expect(find.text('Parts total: Rs. 303'), findsOneWidget);
    expect(find.text('Final total: Rs. 2803'), findsOneWidget);
    expect(find.byTooltip('Remove row'), findsNWidgets(3));
    await tester.ensureVisible(find.byTooltip('Remove row').last);
    await tester.tap(find.byTooltip('Remove row').last);
    await tester.pump();
    expect(components, findsNWidgets(3));
    expect(prices, findsNWidgets(3));
    expect(find.text('Parts total: Rs. 53'), findsOneWidget);
    expect(find.text('Final total: Rs. 2553'), findsOneWidget);
    await tapText(tester, 'Add tab');
    await fillPart(tester, 3, 'Fan', '250');

    await tapText(tester, 'Submit');
    await pumpAsync(tester);
    expect(session.api.jobs.first.quotedTotal, 303);
    expect(session.api.jobs.first.components.length, 2);
    expect(session.api.jobs.first.components.first.name, 'Capacitor');
    expect(session.api.jobs.first.components.first.price, 53);
    expect(session.api.jobs.first.components[1].name, 'Fan');
    expect(session.api.jobs.first.components[1].price, 250);
  });

  testWidgets('refusing the repair total leaves only the inspection fee', (
    WidgetTester tester,
  ) async {
    final session = testSession();
    await reachHome(tester, session.state);
    await tapText(tester, 'Services');
    await tapText(tester, 'Plumber');
    await pumpAsync(tester);
    await tapText(tester, 'Karachi Plumbers');
    await tapText(tester, 'Book plumber');
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Describe your service problem'),
      'Kitchen sink leak',
    );
    await tester.pump();
    await tapText(tester, 'Continue');
    session.state.setDomesticPin(
      latitude: 24.8138,
      longitude: 67.0300,
      address: 'Clifton Block 5',
    );
    await tester.pump();
    await tapText(tester, 'Continue');
    await tapText(tester, 'Continue');
    await tapText(tester, 'Confirm');
    await pumpAsync(tester);

    await tester.pumpWidget(const SizedBox());
    await (await SharedPreferences.getInstance()).remove('mobileSession');
    final providerSession = EmergencyRequestState(
      emergencyService: session.api,
      socketService: SilentSocketService(relay: session.api),
      demoUserId: 'user-1',
    );
    await reachSignIn(tester, providerSession);
    await submitStaffName(tester, 'Sign in as provider', 'Karachi Plumbers');
    await tapText(tester, 'VERIFY');
    await pumpAsync(tester);
    providerSession.openJob('dom-1');
    await tester.pump();
    await tapText(tester, 'Accept job');
    await pumpAsync(tester);

    expect(find.text('Complete job'), findsNothing);

    await confirmArrival(tester);
    await fillPart(tester, 0, 'Pipe joint', '1500');
    await tapText(tester, 'Submit');
    await pumpAsync(tester);
    expect(find.text('Waiting for the customer.'), findsOneWidget);
    expect(find.text('Refuse'), findsNothing);

    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(MyApp(requestState: session.state));
    await tester.pump();
    expect(find.text('Rs. 2000'), findsOneWidget);
    await tapText(tester, 'Refuse');
    await pumpAsync(tester);

    expect(find.text('How was Karachi Plumbers?'), findsOneWidget);
    expect(session.state.amountOwed, 'Amount owed: Rs. 500');
    await tapText(tester, 'Home');
    await pumpAsync(tester);
    expect(find.text('How can we help?'), findsOneWidget);
    expect(find.byKey(const Key('home-tracking')), findsNothing);
    expect(find.text('Generate new QR code'), findsNothing);
    expect(find.text('Cash'), findsNothing);
    expect(find.text('JazzCash'), findsNothing);
    expect(find.text('Other'), findsNothing);

    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(MyApp(requestState: providerSession));
    await tester.pump();
    expect(find.text('You were paid Rs. 500'), findsOneWidget);
    expect(find.text('From Test User'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    await tapText(tester, 'Back to home');
    expect(find.text('Provider dashboard'), findsOneWidget);
  });

  testWidgets('a new provider registers with a trade and confirms that business', (
    WidgetTester tester,
  ) async {
    final session = testSession();
    await reachSignIn(tester, session.state);
    await tapText(tester, 'Create account');
    await tapText(tester, 'Register as Provider');

    expect(find.text('Carpenter'), findsOneWidget);
    expect(find.text('Plumber'), findsOneWidget);
    expect(find.text('Electrician'), findsOneWidget);
    expect(find.text('Ambulance number'), findsNothing);

    await tester.enterText(
      find.widgetWithText(TextField, 'Name'),
      'Raja circuitry and electrical works',
    );
    await tester.enterText(
      find.widgetWithText(TextField, 'Phone number'),
      '0334 7654321',
    );
    await tester.enterText(
      find.widgetWithText(TextField, 'CNIC'),
      '42101-6969679-1',
    );
    await tapText(tester, 'Electrician');
    await tapText(tester, 'Continue');
    await pumpAsync(tester);
    await tapText(tester, 'VERIFY');
    await pumpAsync(tester);
    expect(find.text('Provider dashboard'), findsOneWidget);
    expect(find.text('Raja circuitry and electrical works'), findsOneWidget);
    expect(find.text('Is this you?'), findsNothing);
    expect(find.text('Kashif electric wala · Electrician'), findsNothing);
    expect(session.api.providerInserts, 1);
  });

  Future<void> fillProviderForm(WidgetTester tester, String name) async {
    await tester.enterText(find.widgetWithText(TextField, 'Name'), name);
    await tester.enterText(
      find.widgetWithText(TextField, 'Phone number'),
      '0334 7654321',
    );
    await tester.enterText(
      find.widgetWithText(TextField, 'CNIC'),
      '42101-6969679-1',
    );
    await tapText(tester, 'Electrician');
    await tapText(tester, 'Continue');
    await pumpAsync(tester);
  }

  Future<void> openProviderRegister(WidgetTester tester, TestSession session) async {
    await reachSignIn(tester, session.state);
    await tapText(tester, 'Create account');
    await tapText(tester, 'Register as Provider');
  }

  const rajaMatch = ProviderRow(
    id: 'prov-raja',
    name: 'raja circuitry and electrical works',
    status: 'ONLINE',
    rating: 0,
    inspectionFee: 0,
    specialisationId: 'spec-electrician',
    specialisationName: 'Electrician',
    phone: '0315 6767679',
    cnic: '42201 xxxxxxxx',
  );

  testWidgets('an exact provider name stays on the form with a notice', (
    WidgetTester tester,
  ) async {
    final session = testSession();
    session.api.nameCheckError = const ApiException(
      'A user already exists with that name.',
      statusCode: 409,
    );
    await openProviderRegister(tester, session);
    await fillProviderForm(tester, 'RAJA circuitry and electrical works');

    expect(find.text('A user already exists with that name.'), findsOneWidget);
    expect(find.text('Is this you?'), findsNothing);
    expect(find.text('Register as Provider'), findsOneWidget);
    expect(session.api.providerInserts, 0);
  });

  testWidgets('a partial provider name lists matches and inserts nothing', (
    WidgetTester tester,
  ) async {
    final session = testSession();
    session.api.nameMatches = [rajaMatch];
    await openProviderRegister(tester, session);
    await fillProviderForm(tester, 'Raja circuitry');

    expect(find.text('Is this you?'), findsOneWidget);
    expect(find.text('raja circuitry and electrical works'), findsOneWidget);
    expect(find.text('0315 6767679'), findsOneWidget);
    expect(find.text('CNIC 42201 xxxxxxxx'), findsOneWidget);
    expect(find.text('Create account'), findsOneWidget);
    expect(session.api.providerInserts, 0);
  });

  testWidgets('picking a matching provider opens that dashboard', (
    WidgetTester tester,
  ) async {
    final session = testSession();
    session.api.nameMatches = [rajaMatch];
    await openProviderRegister(tester, session);
    await fillProviderForm(tester, 'Raja circuitry');
    await tapText(tester, 'raja circuitry and electrical works');
    await pumpAsync(tester);

    expect(find.text('Provider dashboard'), findsOneWidget);
    expect(find.text('Is this you?'), findsNothing);
    expect(session.api.providerInserts, 0);
  });

  testWidgets('Create account on the match page inserts the provider', (
    WidgetTester tester,
  ) async {
    final session = testSession();
    session.api.nameMatches = [rajaMatch];
    await openProviderRegister(tester, session);
    await fillProviderForm(tester, 'Raja circuitry');
    await tapText(tester, 'Create account');
    await pumpAsync(tester);

    expect(session.api.providerInserts, 1);
    expect(find.text('Enter verification code'), findsOneWidget);
    await tapText(tester, 'VERIFY');
    await pumpAsync(tester);
    expect(find.text('Provider dashboard'), findsOneWidget);
    expect(find.text('Raja circuitry'), findsOneWidget);
  });

  testWidgets('the demo provider list hides fees', (WidgetTester tester) async {
    final session = testSession();
    await reachSignIn(tester, session.state);
    expect(find.text('Demo: act as a provider'), findsNothing);
    expect(find.text('CONTINUE'), findsOneWidget);
    expect(find.text('Sign in as driver'), findsOneWidget);
    expect(find.text('Sign in as provider'), findsOneWidget);
    expect(find.text('Create account'), findsOneWidget);
    await submitStaffName(tester, 'Sign in as provider', 'Karachi Plumbers');
    await tapText(tester, 'VERIFY');
    await pumpAsync(tester);

    expect(find.text('Provider dashboard'), findsOneWidget);
    expect(find.text('Karachi Plumbers'), findsOneWidget);
    expect(find.text('Select a provider to test.'), findsNothing);
    expect(find.text('Demo: act as a provider'), findsNothing);
    expect(
      find.text('Demo only. Anyone can open any provider here.'),
      findsNothing,
    );
  });
}

class FakeGeolocator extends GeolocatorPlatform with MockPlatformInterfaceMixin {
  FakeGeolocator({this.position});

  final Position? position;

  @override
  Future<bool> isLocationServiceEnabled() async => true;

  @override
  Future<LocationPermission> checkPermission() async => LocationPermission.always;

  @override
  Future<Position> getCurrentPosition({LocationSettings? locationSettings}) {
    final found = position;
    if(found == null) {
      return Completer<Position>().future;
    }
    return Future.value(found);
  }
}

class RecordingNotifier extends ProviderNotifier {
  var started = 0;
  var banners = 0;
  VoidCallback? tap;

  @override
  Future<void> start({required VoidCallback onTap}) async {
    started += 1;
    tap = onTap;
  }

  @override
  Future<void> showNewJobs() async {
    banners += 1;
  }
}

class SilentSocketService extends EmergencySocketService {
  SilentSocketService({this.relay});

  final FakeEmergencyService? relay;

  void Function(String ambulanceId, String status)? driverAmbulanceListener;
  void Function(EmergencyCall offer)? driverOfferListener;
  void Function(String requestId)? driverTakenListener;
  void Function(EmergencyOutcome outcome)? outcomeListener;
  void Function(EmergencyRequestResult result)? assignedListener;
  void Function()? searchEndedListener;
  String? joinedEmergencyId;
  String? joinedDomesticId;

  @override
  void connectDriver({
    required String driverId,
    required void Function(EmergencyCall call) onCall,
    void Function(String ambulanceId, String status)? onAmbulance,
    void Function(EmergencyCall offer)? onOffer,
    void Function(String requestId)? onTaken,
  }) {
    driverAmbulanceListener = onAmbulance;
    driverOfferListener = onOffer;
    driverTakenListener = onTaken;
  }

  @override
  void disconnectDriver() {}

  @override
  void connectProvider({
    required String providerId,
    required void Function(DomesticBooking booking, [String event]) onBooking,
  }) {
    relay?.listeners.add(onBooking);
  }

  @override
  void relayDomestic(String event, String requestId) {
    final jobs = relay?.jobs ?? const <DomesticBooking>[];
    DomesticBooking? match;
    for(final job in jobs) {
      if(job.requestId == requestId) {
        match = job;
        break;
      }
    }
    if(match == null) {
      return;
    }
    for(final listener in List.of(relay!.listeners)) {
      listener(match, event);
    }
  }

  @override
  void disconnectProvider() {}

  @override
  void connectDomestic({
    required String requestId,
    required void Function(DomesticBooking booking, [String event]) onBooking,
  }) {
    joinedDomesticId = requestId;
    relay?.listeners.add(onBooking);
  }

  @override
  void disconnectDomestic() {}

  @override
  void connect({
    required String requestId,
    required void Function(EmergencyOutcome outcome) onOutcome,
    void Function(EmergencyRequestResult result)? onAssigned,
    void Function(EmergencyCall call)? onPickedUp,
    void Function(EmergencyCompletion completion)? onCompleted,
    void Function(String message, AmbulanceAssignment? assignment)?
        onCallerMessage,
    void Function()? onSearchEnded,
    void Function()? onDisconnected,
    void Function()? onReconnected,
  }) {
    joinedEmergencyId = requestId;
    outcomeListener = onOutcome;
    assignedListener = onAssigned;
    searchEndedListener = onSearchEnded;
  }

  @override
  void disconnect() {}
}

class FakeEmergencyService extends EmergencyService {
  var emergencyPosts = 0;
  var domesticPosts = 0;
  var cancelCalls = 0;
  var reassignCalls = 0;
  var declineCalls = 0;
  double? reassignLat;
  double? reassignLng;
  ApiException? reassignError;
  ApiException? acceptError;
  bool windowAvailable = true;

  @override
  Future<bool> domesticWindowAvailable(String providerId, DateTime start) async => windowAvailable;
  EmergencyCall? portalCall;
  String? portalStatus;
  final jobs = <DomesticBooking>[];
  final listeners = <void Function(DomesticBooking booking, [String event])>[];
  EmergencyRequestResult? scriptedEmergencyResult;
  EmergencyCall? savedCall;
  final savedCalls = <String, EmergencyCall>{};
  Exception? scriptedEmergencyError;

  final ambulances = [
    const AmbulanceRow(
      id: 'amb-1',
      label: 'A-01',
      status: 'FREE',
      driverId: 'drv-1',
      driverName: 'Sara Khan',
    ),
  ];

  final callers = [
    const CallerRow(
      id: 'user-demo',
      name: 'Hal Jordan',
      phone: '+92 300 0000001',
    ),
  ];

  final providers = [
    const ProviderRow(
      id: 'prov-1',
      name: 'Karachi Plumbers',
      status: 'ONLINE',
      rating: 4.6,
      inspectionFee: 500,
      specialisationId: 'spec-plumber',
      specialisationName: 'Plumber',
    ),
  ];

  FakeEmergencyService({this.portalCall});

  @override
  Future<List<HospitalRow>> listHospitals() async {
    throw const ApiException('The hospital list could not be loaded.');
  }

  DomesticBooking booking({
    required String requestId,
    required String description,
    required String address,
    String status = 'PENDING',
    double? lat,
    double? lng,
    String? userId,
    DateTime? scheduledAt,
    DateTime? startedAt,
    DateTime? finishedAt,
    bool waitingToStart = false,
    List<String> photoIds = const [],
  }) {
    return DomesticBooking(
      photoIds: photoIds,
      requestId: requestId,
      status: status,
      description: description,
      address: address,
      userName: 'Test User',
      userId: userId,
      providerName: 'Karachi Plumbers',
      providerRating: 4.6,
      inspectionFee: 500,
      specialisationName: 'Plumber',
      lat: lat,
      lng: lng,
      providerLat: 24.86222,
      providerLng: 67.02968,
      updatedAt: DateTime.utc(2026, 10, 29, 12),
      scheduledAt: scheduledAt,
      startedAt: startedAt,
      finishedAt: finishedAt,
      waitingToStart: waitingToStart,
    );
  }

  void seedJobs(List<DomesticBooking> seeded) {
    jobs
      ..clear()
      ..addAll(seeded);
  }

  EmergencyCall callWith({
    required String status,
    String? hospitalName,
    String? hospitalAddress,
  }) {
    return EmergencyCall(
      requestId: 'req-1',
      status: status,
      pickupAddress: 'Clifton Block 5',
      emergencyDescription: 'Accident',
      peopleCount: 2,
      callerPhone: '+92 300 0000000',
      hospitalName: hospitalName,
      hospitalAddress: hospitalAddress,
      assignedDriverId: 'drv-1',
    );
  }

  @override
  Future<EmergencyRequestResult> createEmergencyRequest({
    required double lat,
    required double lng,
    required String address,
    required String description,
    required int peopleCount,
    required String inputMethod,
    String? additionalDetails,
    String? callerPhone,
    String? callerName,
  }) async {
    emergencyPosts += 1;
    final error = scriptedEmergencyError;
    if(error != null) {
      scriptedEmergencyError = null;
      throw error;
    }
    final scripted = scriptedEmergencyResult;
    if(scripted != null) {
      scriptedEmergencyResult = null;
      return scripted;
    }
    throw ApiException('Tests must not send an emergency request.');
  }

  @override
  Future<void> completeEmergencyRequest({required String requestId}) async {}

  @override
  Future<EmergencyCall> loadEmergencyRequest(String requestId) async {
    if(savedCall?.requestId == requestId) {
      return savedCall!;
    }
    if(savedCalls[requestId] case final call?) {
      return call;
    }
    throw const ApiException('No saved ambulance request in this test.');
  }

  @override
  Future<List<AmbulanceRow>> listAmbulances() async => ambulances;

  @override
  Future<String> setDriverAvailability({
    required String driverId,
    required bool available,
  }) async {
    return available ? 'FREE' : 'UNAVAILABLE';
  }

  @override
  Future<DriverPortal> loadDriverPortal(String driverId) async {
    return DriverPortal(
      driverName: 'Sara Khan',
      ambulanceLabel: 'A-01',
      ambulanceStatus: portalStatus ?? (portalCall == null ? 'FREE' : 'BUSY'),
      activeRequest: portalCall,
    );
  }

  @override
  Future<EmergencyCall> updateDriverRequest({
    required String driverId,
    required String requestId,
    required String action,
  }) async {
    if(action == 'accept') {
      final error = acceptError;
      if(error != null) {
        throw error;
      }
      portalCall = callWith(status: 'ASSIGNED');
    }
    else if(action == 'pickup') {
      portalCall = callWith(
        status: 'PICKED_UP',
        hospitalName: 'Parklane Hospital',
        hospitalAddress: 'Clifton, Karachi',
      );
    }
    else if(action == 'hospital') {
      portalCall = callWith(
        status: 'ARRIVED',
        hospitalName: 'Parklane Hospital',
        hospitalAddress: 'Clifton, Karachi',
      );
    }
    else {
      final completed = callWith(
        status: 'COMPLETED',
        hospitalName: 'Parklane Hospital',
        hospitalAddress: 'Clifton, Karachi',
      );
      portalCall = null;
      return completed;
    }
    return portalCall!;
  }

  @override
  Future<void> declineDriverRequest({
    required String driverId,
    required String requestId,
  }) async {
    declineCalls += 1;
  }

  @override
  Future<DriverReassignment> reassignDriverRequest({
    required String driverId,
    required String requestId,
    double? lat,
    double? lng,
  }) async {
    reassignCalls += 1;
    reassignLat = lat;
    reassignLng = lng;
    final error = reassignError;
    if(error != null) {
      throw error;
    }
    portalCall = null;
    return const DriverReassignment(
      ambulanceId: 'amb-1',
      status: 'UNAVAILABLE',
      replacementRequestId: 'req-1',
      reassignmentStatus: 'ASSIGNED',
      callerMessage: 'Your ambulance has changed to A-02.',
      request: null,
    );
  }

  @override
  Future<List<CallerRow>> listCallers() async => callers;

  var providerInserts = 0;
  var nameMatches = <ProviderRow>[];
  ApiException? nameCheckError;

  @override
  Future<List<ProviderRow>> checkProviderName({
    required String name,
    String? trade,
  }) async {
    final error = nameCheckError;
    if(error != null) {
      throw error;
    }
    return nameMatches;
  }

  @override
  Future<ProviderRow> registerProvider({
    required String name,
    required String phone,
    required String cnic,
    required String trade,
    String addressLine1 = '',
    String addressLine2 = '',
  }) async {
    providerInserts += 1;
    final created = ProviderRow(
      id: 'prov-new',
      name: name,
      status: 'ONLINE',
      rating: 0,
      inspectionFee: 0,
      specialisationId: 'spec-new',
      specialisationName: trade,
      phone: phone,
    );
    providers.add(created);
    return created;
  }

  @override
  Future<AmbulanceRow> registerDriver({
    required String name,
    required String phone,
    required String ambulanceLabel,
  }) async {
    return AmbulanceRow(
      id: 'amb-new',
      label: ambulanceLabel.toUpperCase(),
      status: 'FREE',
      driverId: 'drv-new',
      driverName: name,
      driverPhone: phone,
      latitude: 24.86,
      longitude: 67.05,
    );
  }

  @override
  Future<CallerRow> registerCaller({
    required String name,
    required String phone,
  }) async {
    final created = CallerRow(id: 'user-new', name: name, phone: phone);
    callers.add(created);
    return created;
  }

  @override
  Future<List<ProviderRow>> listProviders() async => providers;

  @override
  Future<double> setProviderRating({
    required String providerId,
    required int rating,
  }) async {
    final index = providers.indexWhere((row) => row.id == providerId);
    if(index == -1) {
      return rating.toDouble();
    }
    final current = providers[index];
    final saved = ((current.rating + rating) / 2 * 10).round() / 10;
    providers[index] = current.withRating(saved);
    return saved;
  }

  @override
  Future<double> setInspectionFee({
    required String providerId,
    required double inspectionFee,
  }) async {
    return inspectionFee;
  }

  @override
  Future<DomesticBooking> createDomesticRequest({
    required String userId,
    required String providerId,
    required String specialisationId,
    required String description,
    required String address,
    double? lat,
    double? lng,
    DateTime? scheduledAt,
    String? photoSubmission,
    List<String> photoIds = const [],
  }) async {
    domesticPosts += 1;
    final created = booking(
      requestId: 'dom-$domesticPosts',
      userId: userId,
      description: description,
      address: address,
      lat: lat,
      lng: lng,
      scheduledAt: scheduledAt?.toUtc(),
      photoIds: photoIds,
    );
    jobs.add(created);
    return created;
  }

  @override
  Future<List<DomesticBooking>> listProviderRequests(String providerId) async {
    return List.of(jobs);
  }

  @override
  Future<DomesticBooking> loadDomesticRequest(String requestId) async =>
      jobs.firstWhere((job) => job.requestId == requestId);

  @override
  Future<DomesticBooking> acceptProviderRequest({
    required String providerId,
    required String requestId,
  }) async {
    final index = jobs.indexWhere((job) => job.requestId == requestId);
    final current = jobs[index];
    final waiting = current.scheduledAt != null || jobs.any((job) =>
        job.startedAt != null && job.finishedAt == null);
    final accepted = DomesticBooking(
      requestId: current.requestId,
      status: 'ACCEPTED',
      description: current.description,
      address: current.address,
      userName: current.userName,
      providerName: current.providerName,
      providerRating: current.providerRating,
      inspectionFee: current.inspectionFee,
      specialisationName: current.specialisationName,
      lat: current.lat,
      lng: current.lng,
      providerLat: current.providerLat,
      providerLng: current.providerLng,
      updatedAt: current.updatedAt,
      scheduledAt: current.scheduledAt,
      startedAt: waiting ? null : current.updatedAt ?? DateTime.now(),
      waitingToStart: waiting,
      photoIds: current.photoIds,
    );
    jobs[index] = accepted;
    return accepted;
  }

  @override
  Future<DomesticBooking> startProviderRequest(String providerId, String requestId) async {
    final index = jobs.indexWhere((job) => job.requestId == requestId);
    final job = jobs[index];
    return jobs[index] = booking(
      requestId: requestId, status: 'ACCEPTED', description: job.description,
      address: job.address, scheduledAt: job.scheduledAt, startedAt: DateTime.now(),
    );
  }

  @override
  Future<DomesticBooking> finishProviderRequest(String providerId, String requestId) async {
    final index = jobs.indexWhere((job) => job.requestId == requestId);
    final job = jobs[index];
    return jobs[index] = booking(
      requestId: requestId, status: 'ACCEPTED', description: job.description,
      address: job.address, scheduledAt: job.scheduledAt, startedAt: job.startedAt,
      finishedAt: DateTime.now(),
    );
  }

  @override
  Future<DomesticBooking> cancelDomesticRequest(String requestId) async {
    cancelCalls += 1;
    final index = jobs.indexWhere((job) => job.requestId == requestId);
    final current = jobs[index];
    final cancelled = booking(
      requestId: requestId,
      description: current.description,
      address: current.address,
      status: 'CANCELLED',
    );
    jobs[index] = cancelled;
    for(final listener in List.of(listeners)) {
      listener(cancelled);
    }
    return cancelled;
  }

  DomesticBooking withReceipt(
    String requestId, {
    required String receiptStatus,
    double? quotedTotal,
    double? finalTotal,
    List<({String name, double price})>? components,
  }) {
    final index = jobs.indexWhere((job) => job.requestId == requestId);
    final current = jobs[index];
    final updated = DomesticBooking(
      requestId: current.requestId,
      status: current.status,
      description: current.description,
      address: current.address,
      userName: current.userName,
      providerName: current.providerName,
      providerRating: current.providerRating,
      inspectionFee: current.inspectionFee,
      specialisationName: current.specialisationName,
      quotedTotal: quotedTotal ?? current.quotedTotal,
      receiptInspectionFee: current.inspectionFee,
      finalTotal: finalTotal,
      receiptStatus: receiptStatus,
      finishedAt: current.finishedAt,
      components: components ?? current.components,
      lat: current.lat,
      lng: current.lng,
      providerLat: current.providerLat,
      providerLng: current.providerLng,
      updatedAt: current.updatedAt,
    );
    jobs[index] = updated;
    for(final listener in List.of(listeners)) {
      listener(updated);
    }
    return updated;
  }

  @override
  Future<DomesticBooking> submitRepairCost({
    required String providerId,
    required String requestId,
    required double quotedTotal,
    required List<({String name, double price})> components,
  }) async {
    return withReceipt(
      requestId,
      receiptStatus: 'NEGOTIABLE',
      quotedTotal: quotedTotal,
      components: components,
    );
  }

  @override
  Future<DomesticBooking> decideRepairCost({
    required String requestId,
    required bool accept,
  }) async {
    final current = jobs.firstWhere((job) => job.requestId == requestId);
    final fee = current.receiptInspectionFee ?? 0;
    return withReceipt(
      requestId,
      receiptStatus: accept ? 'ACCEPTED' : 'DECLINED',
      finalTotal: accept ? fee + (current.quotedTotal ?? 0) : fee,
    );
  }

  var presenceCodeCalls = 0;
  var presenceCodeLifetime = const Duration(seconds: 30);
  ApiException? presenceCodeError;
  ApiException? presenceScanError;
  final scannedCodes = <String>[];

  @override
  Future<({String code, DateTime expiresAt})> presenceCode({
    required String requestId,
    double? lat,
    double? lng,
  }) async {
    presenceCodeCalls++;
    if(presenceCodeError case final error?) throw error;
    return (
      code: 'presence-$requestId-$presenceCodeCalls',
      expiresAt: DateTime.now().add(presenceCodeLifetime),
    );
  }

  @override
  Future<DomesticBooking> presenceScan({
    required String requestId,
    required String code,
    double? lat,
    double? lng,
  }) async {
    scannedCodes.add(code);
    if(presenceScanError case final error?) throw error;
    return jobs.singleWhere((job) => job.requestId == requestId);
  }
}

const presenceTestJob = DomesticBooking(
  requestId: 'dom-1',
  status: 'ACCEPTED',
  description: 'Pipe leak',
  address: 'Clifton Block 5',
  userName: 'Test User',
  providerName: 'Karachi Plumbers',
  providerRating: 4.6,
  inspectionFee: 500,
  specialisationName: 'Plumber',
  receiptStatus: 'ACCEPTED',
  finalTotal: 2500,
);

const offeredCall = EmergencyCall(
  requestId: 'req-1',
  status: 'QUEUED',
  pickupAddress: 'Clifton Block 5',
  emergencyDescription: 'Accident',
  peopleCount: 2,
  callerPhone: '+92 300 0000000',
  hospitalName: null,
  hospitalAddress: null,
  assignedDriverId: null,
);

class TestSession {
  TestSession({required this.api, required this.socket, required this.state});

  final FakeEmergencyService api;
  final SilentSocketService socket;
  final EmergencyRequestState state;
}

TestSession testSession({
  JobPhotos? jobPhotos,
  String demoUserId = 'user-1',
  bool withCall = true,
  Stream<bool>? radioStream,
  Future<http.Response> Function(Uri)? providerDistanceGet,
}) {
  final api = FakeEmergencyService(
    portalCall: withCall
        ? EmergencyCall(
            requestId: 'req-1',
            status: 'ASSIGNED',
            pickupAddress: 'Clifton Block 5',
            emergencyDescription: 'Accident',
            peopleCount: 2,
            callerPhone: '+92 300 0000000',
            hospitalName: null,
            hospitalAddress: null,
            assignedDriverId: 'drv-1',
            additionalDetails: 'I am burnt',
          )
        : null,
  );
  final socket = SilentSocketService(relay: api);
  return TestSession(
    api: api,
    socket: socket,
    state: EmergencyRequestState(
      jobPhotos: jobPhotos,
      emergencyService: api,
      socketService: socket,
      demoUserId: demoUserId,
      positionReader: () async => (lat: 24.8138, lng: 67.0300),
      radioStream: radioStream,
      providerDistanceGet: providerDistanceGet ?? (_) async => distanceTable([]),
    ),
  );
}

ProviderRow sortProvider(
  String name, {
  required String trade,
  double rating = 4.4,
  double? latitude,
}) => ProviderRow(
  id: name,
  name: name,
  status: 'ONLINE',
  rating: rating,
  inspectionFee: 500,
  specialisationId: trade,
  specialisationName: trade,
  addressLine1: 'Clifton Block 5',
  latitude: latitude,
  longitude: latitude == null ? null : 67.03,
);

http.Response distanceTable(List<num?> distances) =>
    http.Response(jsonEncode({'code': 'Ok', 'distances': [distances]}), 200);

Future<void> reachOfflineMode(
  WidgetTester tester,
  StreamController<bool> radio,
) async {
  radio.add(false);
  await tester.pump();
  await tester.pump(const Duration(seconds: 30));
  await tester.pump(const Duration(seconds: 3));
  await tester.pump();
}

Future<void> pumpAsync(WidgetTester tester) async {
  await tester.pump();
  await tester.pump();
}

Future<void> confirmArrival(WidgetTester tester) async {
  await tapText(tester, 'Arrived');
  await tester.pump();
  await tester.drag(
    find.byKey(const Key('arrival-swipe')),
    const Offset(800, 0),
  );
  await tester.pump();
}

Future<TestSession> reachAmbulanceRequest(WidgetTester tester) async {
  final session = testSession();
  await tester.pumpWidget(MyApp(requestState: session.state));
  await tester.tap(find.text('GET STARTED'));
  await tester.pump();
  await tester.tap(find.text('CONTINUE'));
  await tester.pump();
  await submitCallerName(tester, 'hal jordan');
  await tester.tap(find.text('VERIFY'));
  await tester.pump();
  await tester.tap(find.text('Emergency help'));
  await tester.pump();
  await tester.tap(find.text('Ambulance'));
  await tester.pump();
  session.state.setTestAmbulanceRequest(
    latitude: 24.8138,
    longitude: 67.0300,
    address: 'Clifton Block 5',
    incident: 'Accident',
    people: 2,
  );
  await tester.pump();
  await tester.ensureVisible(find.text('CONTINUE'));
  await tester.pump();
  await tester.tap(find.text('CONTINUE'));
  await tester.pump();
  session.state.goTo(EmergencyScreen.emergencyDetails);
  await tester.pump();
  await tester.tap(find.text('CONTINUE NOW'));
  await tester.pump();
  expect(find.text('REQUEST NOW'), findsOneWidget);
  return session;
}

void addHassanAli(FakeEmergencyService api) {
  api.ambulances.add(
    const AmbulanceRow(
      id: 'amb-2',
      label: 'A-02',
      status: 'FREE',
      driverId: 'drv-2',
      driverName: 'Hassan Ali',
      driverPhone: '+92 301 1234567',
    ),
  );
}

Future<void> submitStaffName(
  WidgetTester tester,
  String link,
  String name,
) async {
  await tapText(tester, link);
  await tester.enterText(
    find.widgetWithText(TextField, 'Name or phone number'),
    name,
  );
  await tester.pump();
  await tapText(tester, 'CONTINUE');
  await pumpAsync(tester);
}

Future<void> reachSignIn(
  WidgetTester tester,
  EmergencyRequestState state,
) async {
  await tester.pumpWidget(MyApp(requestState: state));
  await tester.tap(find.text('GET STARTED'));
  await tester.pump();
  await tester.tap(find.text('CONTINUE'));
  await tester.pump();
}

Future<void> reachDriverCall(
  WidgetTester tester,
  EmergencyRequestState state,
) async {
  await reachSignIn(tester, state);
  await submitStaffName(tester, 'Sign in as driver', 'Sara Khan');
  await tester.tap(find.text('VERIFY'));
  await pumpAsync(tester);
}

Future<void> fillPart(
  WidgetTester tester,
  int row,
  String component,
  String price,
) async {
  await tester.enterText(
    find.widgetWithText(TextField, 'Component').at(row),
    component,
  );
  await tester.enterText(find.widgetWithText(TextField, 'Price').at(row), price);
  await tester.pump();
}

Future<void> openProviderLocation(
  WidgetTester tester,
  EmergencyRequestState state,
) async {
  await reachHome(tester, state);
  await tapText(tester, 'Services');
  await tapText(tester, 'Plumber');
  await pumpAsync(tester);
  await tapText(tester, 'Karachi Plumbers');
  await tapText(tester, 'Book plumber');
  await tester.enterText(
    find.widgetWithText(TextFormField, 'Describe your service problem'),
    'Kitchen sink leak',
  );
  await tester.pump();
  await tapText(tester, 'Continue');
}

Future<void> submitCallerName(WidgetTester tester, String name) async {
  await tester.enterText(
    find.widgetWithText(TextField, 'Name or phone number'),
    name,
  );
  await tester.pump();
  await tapText(tester, 'CONTINUE');
  await pumpAsync(tester);
}

Future<void> reachHome(
  WidgetTester tester,
  EmergencyRequestState state,
) async {
  await reachSignIn(tester, state);
  await submitCallerName(tester, 'hal jordan');
  await tapText(tester, 'VERIFY');
}

EmergencyCall trackedCall(
  String id, {
  String status = 'ASSIGNED',
  AmbulanceAssignment? assignment,
  String? hospitalName,
  DateTime? updatedAt,
}) {
  return EmergencyCall(
    requestId: id,
    status: status,
    pickupAddress: 'Clifton Block 5',
    emergencyDescription: 'Accident',
    peopleCount: 1,
    callerPhone: '+92 300 0000001',
    hospitalName: hospitalName,
    hospitalAddress: hospitalName == null ? null : 'Clifton Block 2',
    assignedDriverId: null,
    assignment: assignment,
    updatedAt: updatedAt,
  );
}

DomesticBooking trackedJob(String id, {String status = 'PENDING'}) {
  return DomesticBooking(
    requestId: id,
    status: status,
    description: 'Kitchen sink leak',
    address: 'Clifton Block 5',
    userName: 'Hal Jordan',
    userId: 'user-demo',
    providerName: 'Karachi Plumbers',
    providerRating: 4.6,
    inspectionFee: 500,
    specialisationName: 'Plumber',
    providerId: 'prov-1',
    providerPhone: '+92 321 5550000',
  );
}

void addTrackedCall(TestSession session, EmergencyCall call, DateTime madeAt) {
  session.state.emergencyRequests.add((
    id: call.requestId,
    address: call.pickupAddress,
    happened: call.emergencyDescription,
    people: call.peopleCount,
    status: call.status,
    madeAt: madeAt,
    details: null,
  ));
  session.api.savedCalls[call.requestId] = call;
}

void addTrackedJob(TestSession session, DomesticBooking booking, DateTime madeAt) {
  session.state.domesticHistory.add((
    id: booking.requestId,
    trade: 'Plumber',
    status: 'Ongoing',
    issue: booking.description,
    address: booking.address,
    owed: '',
    madeAt: madeAt,
  ));
  session.api.jobs.add(booking);
}

Future<TestSession> homeWithBookings(
  WidgetTester tester,
  void Function(TestSession session) seed,
) async {
  final session = testSession();
  await reachHome(tester, session.state);
  await pumpAsync(tester);
  seed(session);
  await session.state.refreshOpenBookings();
  await tester.pump();
  return session;
}

Finder inCard(String id, String text) => find.descendant(
  of: find.byKey(ValueKey('tracking-card-$id')),
  matching: find.text(text),
);

String slotValue(WidgetTester tester, String id, int slot) =>
    tester.widget<Text>(find.byKey(ValueKey('tracking-value-$id-$slot'))).data!;

Color? dotColor(WidgetTester tester, int index) {
  final dot = tester.widget<Container>(find.byKey(ValueKey('tracking-dot-$index')));
  return (dot.decoration! as BoxDecoration).color;
}

Future<void> swipeTracking(WidgetTester tester) async {
  await tester.drag(find.byKey(const Key('home-tracking')), const Offset(-500, 0));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 500));
  await tester.pump(const Duration(milliseconds: 500));
}

Future<void> tapText(WidgetTester tester, String text) async {
  final finder = find.text(text);
  await tester.ensureVisible(finder);
  await tester.pump();
  await tester.tap(finder);
  await tester.pump();
}
