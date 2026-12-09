import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' show FontFeature, ImageFilter;

import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:provider/provider.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:record/record.dart';
import 'package:url_launcher/url_launcher.dart';

import 'services/emergency_request_state.dart';
import 'services/emergency_service.dart';
import 'theme/app_theme.dart';
import 'job_photo_widgets.dart';

class EmergencyFlow extends StatefulWidget {
  const EmergencyFlow({super.key});

  @override
  State<EmergencyFlow> createState() => _EmergencyFlowState();
}

class _EmergencyFlowState extends State<EmergencyFlow>
    with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState lifecycle) {
    if(lifecycle == AppLifecycleState.resumed) {
      context.read<EmergencyRequestState>().resumeSession();
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<EmergencyRequestState>();
    final screen = _screenFor(state);
    if(!Platform.isAndroid || !state.hasSession) {
      return screen;
    }
    return PopScope<void>(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if(!didPop) {
          unawaited(SystemNavigator.pop());
        }
      },
      child: screen,
    );
  }

  Widget _screenFor(EmergencyRequestState state) {
    switch(state.offlineStage) {
      case OfflineStage.reconnecting:
        return const _ReconnectingScreen(notice: false);
      case OfflineStage.notice:
        return const _ReconnectingScreen(notice: true);
      case OfflineStage.offline:
        return const _OfflineScreen();
      case OfflineStage.none:
        break;
    }

    switch (state.currentScreen) {
      case EmergencyScreen.splash:
        return const _SplashScreen();
      case EmergencyScreen.onboarding:
        return const _OnboardingScreen();
      case EmergencyScreen.login:
        return const _LoginScreen();
      case EmergencyScreen.staffSignIn:
        return const _StaffSignInScreen();
      case EmergencyScreen.otp:
        return const _OtpScreen();
      case EmergencyScreen.roleChoice:
        return const _RoleChoiceScreen();
      case EmergencyScreen.register:
        return const _RegisterScreen();
      case EmergencyScreen.driverJob:
        return const _DriverJobScreen();
      case EmergencyScreen.services:
        return const _ServicesScreen();
      case EmergencyScreen.requests:
        return const _RequestsScreen();
      case EmergencyScreen.profile:
        return const _ProfileScreen();
      case EmergencyScreen.tradeDetail:
        return const _TradeDetailScreen();
      case EmergencyScreen.serviceDescription:
        return const _ServiceDescriptionScreen();
      case EmergencyScreen.serviceLocation:
        return const _ServiceLocationScreen();
      case EmergencyScreen.serviceSchedule:
        return const _ServiceScheduleScreen();
      case EmergencyScreen.serviceConfirm:
        return const _ServiceConfirmScreen();
      case EmergencyScreen.domesticJob:
        return const _DomesticJobScreen();
      case EmergencyScreen.costReview:
        return const _CostReviewScreen();
      case EmergencyScreen.providerDashboard:
        return const _ProviderDashboardScreen();
      case EmergencyScreen.providerIncoming:
        return const _ProviderIncomingScreen();
      case EmergencyScreen.providerNameMatch:
        return const _ProviderNameMatchScreen();
      case EmergencyScreen.providerRequest:
        return const _ProviderRequestScreen();
      case EmergencyScreen.providerAccepted:
        return const _ProviderAcceptedScreen();
      case EmergencyScreen.providerEnRoute:
        return const _ProviderEnRouteScreen();
      case EmergencyScreen.providerJob:
        return const _ProviderJobScreen();
      case EmergencyScreen.providerScan:
        return const _ProviderScanScreen();
      case EmergencyScreen.providerPaid:
        return const _ProviderPaidScreen();
      case EmergencyScreen.home:
        return const _HomeScreen();
      case EmergencyScreen.homeLocation:
        return const _HomeLocationScreen();
      case EmergencyScreen.emergencyType:
        return const _EmergencyTypeScreen();
      case EmergencyScreen.emergencyLocation:
        return const _EmergencyLocationScreen();
      case EmergencyScreen.emergencySpeak:
        return const _EmergencySpeakScreen();
      case EmergencyScreen.emergencyDetails:
        return const _EmergencyDetailsScreen();
      case EmergencyScreen.emergencyConfirm:
        return const _EmergencyConfirmScreen();
      case EmergencyScreen.emergencySearch:
        return const _EmergencySearchScreen();
      case EmergencyScreen.emergencyAssigned:
        return const _EmergencyAssignedScreen();
      case EmergencyScreen.emergencyBusy:
        return const _EmergencyBusyScreen();
      case EmergencyScreen.emergencyEnRoute:
        return const _EmergencyEnRouteScreen();
      case EmergencyScreen.emergencyApproaching:
        return const _EmergencyApproachingScreen();
      case EmergencyScreen.emergencyArrived:
        return const _EmergencyArrivedScreen();
      case EmergencyScreen.emergencyComplete:
        return const _EmergencyCompleteScreen();
    }
  }
}

const _presenceScreenChannel = MethodChannel('com.madadplus/screen_secure');

Future<void> _setPresenceScreenSecure(bool secure) async {
  try {
    await _presenceScreenChannel.invokeMethod<void>('setSecure', secure);
  } on MissingPluginException {
    return;
  }
}

final _pressSpring = SpringDescription.withDampingRatio(
  mass: 1,
  stiffness: 1000,
  ratio: 1,
);

final _settleSpring = SpringDescription.withDampingRatio(
  mass: 1,
  stiffness: 440,
  ratio: 1,
);

final _presenceSpring = SpringDescription.withDurationAndBounce(
  duration: const Duration(milliseconds: 400),
);

final _offerSpring = SpringDescription.withDampingRatio(
  mass: 1,
  stiffness: 480,
  ratio: 0.78,
);

TextStyle? _largeTitle(BuildContext context) {
  return Theme.of(context).textTheme.headlineLarge?.copyWith(
    height: 1.08,
    letterSpacing: -0.6,
  );
}

InputDecoration _emergencyField({required String label, String? hint}) {
  const radius = BorderRadius.all(Radius.circular(12));
  const border = OutlineInputBorder(
    borderRadius: radius,
    borderSide: BorderSide(color: AppColors.line),
  );
  return InputDecoration(
    labelText: label,
    hintText: hint,
    filled: true,
    fillColor: Color(0xFFFFF1F2),
    border: border,
    enabledBorder: border,
    focusedBorder: const OutlineInputBorder(
      borderRadius: radius,
      borderSide: BorderSide(color: AppColors.red, width: 2),
    ),
  );
}

TextStyle? _sectionTitle(BuildContext context) {
  return Theme.of(context).textTheme.headlineMedium?.copyWith(
    height: 1.15,
    letterSpacing: -0.4,
  );
}

const _monthNames = [
  'January',
  'February',
  'March',
  'April',
  'May',
  'June',
  'July',
  'August',
  'September',
  'October',
  'November',
  'December',
];

DateTime dateOnly(DateTime value) {
  return DateTime(value.year, value.month, value.day);
}

String fullDateLabel(DateTime day) {
  final date = dateOnly(day);
  return '${date.day} ${_monthNames[date.month - 1]} ${date.year}';
}

String finishedDayLabel(DateTime day) {
  final date = dateOnly(day);
  if(date == dateOnly(DateTime.now())) {
    return 'Today';
  }
  return fullDateLabel(date);
}

String _jobLines(String description) {
  final parts = [
    for(final part in description.split(' · '))
      if(part.trim().isNotEmpty) part.trim(),
  ];
  if(parts.isEmpty) {
    return description;
  }
  return parts.join('\n');
}

(String, String?) _typeAndNote(String description) {
  final lines = _jobLines(description).split('\n');
  if(lines.length < 2) {
    return (lines.first, null);
  }
  return (lines.first, lines.skip(1).join('\n'));
}

Text _providerSectionLabel(BuildContext context, String label) {
  return Text(
    label,
    style: Theme.of(context).textTheme.labelSmall?.copyWith(
      letterSpacing: 0.6,
      fontWeight: FontWeight.w600,
    ),
  );
}

class _SplashScreen extends StatelessWidget {
  const _SplashScreen();

  @override
  Widget build(BuildContext context) {
    return _FlowFrame(
      plainChrome: true,
      fill: true,
      child: _SoftArrive(
        child: Transform.translate(
          offset: const Offset(0, -70),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const _MarkPlate(
              icon: Icons.health_and_safety_rounded,
              color: AppColors.red,
              alignment: Alignment.center,
            ),
            const SizedBox(height: AppSpacing.space5),
            Text(
              'Madad+',
              textAlign: TextAlign.center,
              style: _largeTitle(context),
            ),
            const SizedBox(height: AppSpacing.space2),
            Text(
              'Emergency help and trusted local services.',
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                color: AppColors.muted,
                height: 1.45,
              ),
            ),
            const SizedBox(height: AppSpacing.space6),
            _PressScale(
              child: _ActionButton(
                label: 'GET STARTED',
                onPressed: () {
                  final state = context.read<EmergencyRequestState>();
                  if(!state.sessionLoading) {
                    state.goTo(EmergencyScreen.onboarding);
                  }
                },
              ),
            ),
          ],
        ),
      ),
    )
    );
  }
}

class _OnboardingScreen extends StatelessWidget {
  const _OnboardingScreen();

  @override
  Widget build(BuildContext context) {
    return _FlowFrame(
      plainChrome: true,
      fill: true,
      title: 'Welcome',
      onBack: () {
        context.read<EmergencyRequestState>().goTo(EmergencyScreen.splash);
      },
      child: _SoftArrive(
        child: Transform.translate(
          offset: const Offset(0, -90),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const _MarkPlate(
              icon: Icons.support_agent_rounded,
              color: AppColors.ink,
            ),
            const SizedBox(height: AppSpacing.space5),
            Text('Help when you need it', style: _largeTitle(context)),
            const SizedBox(height: AppSpacing.space3),
            Text(
              'Request emergency help or find a trusted local service provider.',
              style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                color: AppColors.muted,
                height: 1.45,
              ),
            ),
            const SizedBox(height: AppSpacing.space6),
            _PressScale(
              child: _ActionButton(
                label: 'CONTINUE',
                onPressed: () {
                  context.read<EmergencyRequestState>().goTo(
                    EmergencyScreen.login,
                  );
                },
              ),
            ),
          ],
        ),
      ),
      )
    );
  }
}

class _LoginScreen extends StatefulWidget {
  const _LoginScreen();

  @override
  State<_LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<_LoginScreen> {
  final _name = TextEditingController();

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<EmergencyRequestState>();
    final notice = state.callerSignInNotice;
    final loading = state.callerSignInBusy;
    return _FlowFrame(
      plainChrome: true,
      title: 'Sign in',
      onBack: () {
        state.goTo(EmergencyScreen.onboarding);
      },
      child: _SoftArrive(
        child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Sign in to your account', style: _sectionTitle(context)),
          const SizedBox(height: AppSpacing.space5),
          TextField(
            controller: _name,
            keyboardType: TextInputType.text,
            textInputAction: TextInputAction.done,
            onSubmitted: state.submitCallerSignIn,
            decoration: const InputDecoration(
              labelText: 'Name or phone number',
              filled: true,
              fillColor: AppColors.surface,
              contentPadding: EdgeInsets.symmetric(
                horizontal: AppSpacing.space4,
                vertical: AppSpacing.space4,
              ),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.all(Radius.circular(14)),
                borderSide: BorderSide.none,
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.all(Radius.circular(14)),
                borderSide: BorderSide.none,
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.all(Radius.circular(14)),
                borderSide: BorderSide(color: AppColors.focus, width: 1.5),
              ),
            ),
          ),
          if(notice != null) ...[
            const SizedBox(height: AppSpacing.space3),
            _ErrorNotice(message: notice),
          ],
          if(loading) ...[
            const SizedBox(height: AppSpacing.space4),
            const Center(child: CircularProgressIndicator()),
          ],
          const SizedBox(height: AppSpacing.space5),
          _PressScale(
            child: _ActionButton(
              label: 'CONTINUE',
              onPressed: loading
                  ? null
                  : () {
                      state.submitCallerSignIn(_name.text);
                    },
            ),
          ),
          const SizedBox(height: AppSpacing.space4),
          _GroupedLinks(
            links: [
              _GroupedLink('Sign in as driver', state.continueDriverSignIn),
              _GroupedLink('Sign in as provider', state.continueProviderSignIn),
              _GroupedLink(
                'Create account',
                () {
                  state.goTo(EmergencyScreen.roleChoice);
                },
              ),
            ],
          ),
        ],
        ),
      ),
    );
  }
}

class _OtpScreen extends StatelessWidget {
  const _OtpScreen();

  @override
  Widget build(BuildContext context) {
    return _FlowFrame(
      plainChrome: true,
      title: 'Verify phone',
      onBack: () {
        context.read<EmergencyRequestState>().backFromOtp();
      },
      child: _SoftArrive(
        child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Enter verification code', style: _sectionTitle(context)),
          const SizedBox(height: AppSpacing.space2),
          Text(
            'Demo mode: tap verify to continue.',
            style: Theme.of(context).textTheme.bodyLarge?.copyWith(
              color: AppColors.muted,
              height: 1.45,
            ),
          ),
          const SizedBox(height: AppSpacing.space5),
          const Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [_OtpBox(), _OtpBox(), _OtpBox(), _OtpBox()],
          ),
          const SizedBox(height: AppSpacing.space5),
          _PressScale(
            child: _ActionButton(
              label: 'VERIFY',
              onPressed: () {
                context.read<EmergencyRequestState>().verifyCode();
              },
            ),
          ),
        ],
        ),
      ),
    );
  }
}

class _StaffSignInScreen extends StatefulWidget {
  const _StaffSignInScreen();

  @override
  State<_StaffSignInScreen> createState() => _StaffSignInScreenState();
}

class _StaffSignInScreenState extends State<_StaffSignInScreen> {
  final _name = TextEditingController();

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<EmergencyRequestState>();
    final driver = state.accountPath == AccountPath.driver;
    final notice = state.staffSignInNotice ??
        (driver ? state.driverError : state.providersError);
    final loading = state.staffSignInBusy;

    return _FlowFrame(
      plainChrome: true,
      title: driver ? 'Sign in as driver' : 'Sign in as provider',
      onBack: () {
        state.goTo(EmergencyScreen.login);
      },
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextField(
            controller: _name,
            textInputAction: TextInputAction.done,
            onSubmitted: state.submitStaffSignIn,
            decoration: const InputDecoration(
              labelText: 'Name or phone number',
              filled: true,
              fillColor: AppColors.surface,
              contentPadding: EdgeInsets.symmetric(
                horizontal: AppSpacing.space4,
                vertical: AppSpacing.space4,
              ),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.all(Radius.circular(14)),
                borderSide: BorderSide.none,
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.all(Radius.circular(14)),
                borderSide: BorderSide.none,
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.all(Radius.circular(14)),
                borderSide: BorderSide(color: AppColors.focus, width: 1.5),
              ),
            ),
          ),
          if(notice != null) ...[
            const SizedBox(height: AppSpacing.space3),
            _ErrorNotice(message: notice),
          ],
          if(loading) ...[
            const SizedBox(height: AppSpacing.space4),
            const Center(child: CircularProgressIndicator()),
          ],
          const SizedBox(height: AppSpacing.space5),
          _PressScale(
            child: _ActionButton(
              label: 'CONTINUE',
              onPressed: loading
                  ? null
                  : () {
                      state.submitStaffSignIn(_name.text);
                    },
            ),
          ),
        ],
      ),
    );
  }
}

class _RoleChoiceScreen extends StatelessWidget {
  const _RoleChoiceScreen();

  @override
  Widget build(BuildContext context) {
    return _FlowFrame(
      title: 'How are you joining?',
      onBack: () {
        context.read<EmergencyRequestState>().goTo(EmergencyScreen.login);
      },
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Pick the account you are creating.',
            style: Theme.of(context).textTheme.bodyLarge?.copyWith(
              color: AppColors.muted,
              letterSpacing: -0.2,
            ),
          ),
          const SizedBox(height: AppSpacing.space5),
          _JoinGroup(
            rows: [
              _JoinRow(
                label: 'Register as Driver',
                detail: 'Drive an ambulance',
                onPressed: () {
                  context.read<EmergencyRequestState>().chooseAccount(
                    AccountPath.driver,
                  );
                },
              ),
              _JoinRow(
                label: 'Register as User',
                detail: 'Request help',
                onPressed: () {
                  context.read<EmergencyRequestState>().chooseAccount(
                    AccountPath.user,
                  );
                },
              ),
              _JoinRow(
                label: 'Register as Provider',
                detail: 'Offer a trade',
                onPressed: () {
                  context.read<EmergencyRequestState>().chooseAccount(
                    AccountPath.provider,
                  );
                },
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _RegisterScreen extends StatefulWidget {
  const _RegisterScreen();

  @override
  State<_RegisterScreen> createState() => _RegisterScreenState();
}

class _RegisterScreenState extends State<_RegisterScreen> {
  final _name = TextEditingController();
  final _phone = TextEditingController();
  final _ambulance = TextEditingController();
  final _cnic = TextEditingController();
  final _addressLine1 = TextEditingController();
  final _addressLine2 = TextEditingController();

  @override
  void dispose() {
    _name.dispose();
    _phone.dispose();
    _ambulance.dispose();
    _cnic.dispose();
    _addressLine1.dispose();
    _addressLine2.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<EmergencyRequestState>();
    final driver = state.accountPath == AccountPath.driver;
    final provider = state.accountPath == AccountPath.provider;
    final caller = !driver && !provider;
    final title = switch(state.accountPath) {
      AccountPath.driver => 'Register as Driver',
      AccountPath.provider => 'Register as Provider',
      AccountPath.signIn || AccountPath.user => 'Register as User',
    };

    return _FlowFrame(
      title: title,
      onBack: () {
        context.read<EmergencyRequestState>().goTo(EmergencyScreen.roleChoice);
      },
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'This wireframe accepts what you type.',
            style: Theme.of(context).textTheme.bodyLarge?.copyWith(
              color: AppColors.muted,
              letterSpacing: -0.2,
              height: 1.35,
            ),
          ),
          const SizedBox(height: AppSpacing.space5),
          _RegisterFields(
            children: [
              TextField(
                controller: _name,
                textInputAction: TextInputAction.next,
                style: const TextStyle(letterSpacing: -0.2),
                decoration: _registerField('Name'),
              ),
              TextField(
                controller: _phone,
                keyboardType: TextInputType.phone,
                textInputAction: driver || provider
                    ? TextInputAction.next
                    : TextInputAction.done,
                style: const TextStyle(
                  letterSpacing: -0.2,
                  fontFeatures: [FontFeature.tabularFigures()],
                ),
                decoration: _registerField('Phone number'),
              ),
              if(driver)
                TextField(
                  controller: _ambulance,
                  textCapitalization: TextCapitalization.characters,
                  textInputAction: TextInputAction.done,
                  style: const TextStyle(letterSpacing: -0.2),
                  decoration: _registerField('Ambulance number'),
                ),
              if(provider)
                TextField(
                  controller: _cnic,
                  textInputAction: TextInputAction.next,
                  style: const TextStyle(
                    letterSpacing: -0.2,
                    fontFeatures: [FontFeature.tabularFigures()],
                  ),
                  decoration: _registerField('CNIC'),
                ),
              if(provider)
                TextField(
                  controller: _addressLine1,
                  textInputAction: TextInputAction.next,
                  style: const TextStyle(letterSpacing: -0.2),
                  decoration: _registerField('Address line 1'),
                ),
              if(provider)
                TextField(
                  controller: _addressLine2,
                  textInputAction: TextInputAction.done,
                  style: const TextStyle(letterSpacing: -0.2),
                  decoration: _registerField('Address line 2'),
                ),
            ],
          ),
          if(provider) ...[
            const SizedBox(height: AppSpacing.space5),
            Text(
              'Trade',
              style: Theme.of(context).textTheme.labelLarge?.copyWith(
                letterSpacing: -0.1,
              ),
            ),
            const SizedBox(height: AppSpacing.space2),
            _TradeSegment(
              trades: const ['Carpenter', 'Plumber', 'Electrician'],
              selected: state.registerTrade,
              onSelected: state.selectRegisterTrade,
            ),
          ],
          if(state.registerNotice != null) ...[
            const SizedBox(height: AppSpacing.space3),
            _ErrorNotice(message: state.registerNotice!),
          ],
          const SizedBox(height: AppSpacing.space5),
          _JoinContinue(
            label: 'Continue',
            onPressed: state.registerBusy
                ? null
                : () {
                    if(caller) {
                      state.registerCaller(_name.text, _phone.text);
                    }
                    else if(driver) {
                      state.registerDriver(_name.text, _phone.text, _ambulance.text);
                    }
                    else {
                      state.registerProvider(
                        _name.text,
                        _phone.text,
                        _cnic.text,
                        _addressLine1.text,
                        _addressLine2.text,
                      );
                    }
                  },
          ),
        ],
      ),
    );
  }
}

class _ProviderNameMatchScreen extends StatelessWidget {
  const _ProviderNameMatchScreen();

  @override
  Widget build(BuildContext context) {
    final state = context.watch<EmergencyRequestState>();
    final canCreate = state.providerMatchCanCreate;

    return _FlowFrame(
      title: canCreate ? 'Register as Provider' : 'Sign in as provider',
      onBack: () {
        state.goTo(
          canCreate ? EmergencyScreen.register : EmergencyScreen.staffSignIn,
        );
      },
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Is this you?',
            style: Theme.of(context).textTheme.headlineLarge?.copyWith(
              letterSpacing: -0.6,
              height: 1.1,
            ),
          ),
          const SizedBox(height: AppSpacing.space2),
          Text(
            canCreate
                ? 'Tap the business if it is yours. Create account only if none of these are you.'
                : 'Tap the business that is yours.',
            style: Theme.of(context).textTheme.bodyLarge?.copyWith(
              color: AppColors.muted,
              letterSpacing: -0.2,
              height: 1.35,
            ),
          ),
          const SizedBox(height: AppSpacing.space5),
          _JoinGroup(
            rows: [
              for(final provider in state.providerNameMatches)
                _JoinRow(
                  label: provider.name,
                  detail: provider.phone ?? '',
                  extra: 'CNIC ${provider.cnic ?? ''}',
                  onPressed: () {
                    if(canCreate) {
                      state.chooseExistingProvider(provider);
                    }
                    else {
                      state.chooseSignInProvider(provider);
                    }
                  },
                ),
            ],
          ),
          if(state.registerNotice != null) ...[
            const SizedBox(height: AppSpacing.space3),
            _ErrorNotice(message: state.registerNotice!),
          ],
          if(canCreate) ...[
            const SizedBox(height: AppSpacing.space5),
            _JoinContinue(
              label: 'Create account',
              onPressed: state.registerBusy
                  ? null
                  : state.confirmProviderRegistration,
            ),
          ],
        ],
      ),
    );
  }
}

InputDecoration _registerField(String label) {
  return InputDecoration(
    labelText: label,
    floatingLabelBehavior: FloatingLabelBehavior.auto,
    filled: true,
    fillColor: AppColors.surface,
    contentPadding: const EdgeInsets.symmetric(
      horizontal: AppSpacing.space4,
      vertical: AppSpacing.space3,
    ),
    border: InputBorder.none,
    enabledBorder: InputBorder.none,
    focusedBorder: const UnderlineInputBorder(
      borderSide: BorderSide(color: AppColors.focus, width: 2),
    ),
    labelStyle: const TextStyle(
      color: AppColors.muted,
      letterSpacing: -0.1,
    ),
  );
}

class _RegisterFields extends StatelessWidget {
  const _RegisterFields({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(16),
        boxShadow: const [
          BoxShadow(
            color: Color(0x14000000),
            blurRadius: 16,
            offset: Offset(0, 6),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(16),
        child: Column(
          children: [
            for(var index = 0; index < children.length; index++) ...[
              if(index > 0)
                const Divider(height: 1, thickness: 1, color: AppColors.line),
              children[index],
            ],
          ],
        ),
      ),
    );
  }
}

class _JoinGroup extends StatelessWidget {
  const _JoinGroup({required this.rows});

  final List<_JoinRow> rows;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(16),
        boxShadow: const [
          BoxShadow(
            color: Color(0x14000000),
            blurRadius: 16,
            offset: Offset(0, 6),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(16),
        child: Column(
          children: [
            for(var index = 0; index < rows.length; index++) ...[
              if(index > 0)
                const Divider(height: 1, thickness: 1, color: AppColors.line),
              rows[index],
            ],
          ],
        ),
      ),
    );
  }
}

class _JoinRow extends StatelessWidget {
  const _JoinRow({
    required this.label,
    required this.detail,
    required this.onPressed,
    this.extra,
  });

  final String label;
  final String detail;
  final String? extra;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return _PressScale(
      child: Material(
        color: AppColors.surface,
        child: InkWell(
          onTap: onPressed,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 64),
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: AppSpacing.space4,
                vertical: AppSpacing.space3,
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          label,
                          style: Theme.of(context).textTheme.labelLarge?.copyWith(
                            fontSize: 17,
                            letterSpacing: -0.3,
                            height: 1.2,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          detail,
                          style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                            color: AppColors.muted,
                            letterSpacing: -0.1,
                            height: 1.3,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                        if(extra != null)
                          Text(
                            extra!,
                            style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                              color: AppColors.muted,
                              letterSpacing: -0.1,
                              height: 1.3,
                              fontFeatures: const [FontFeature.tabularFigures()],
                            ),
                          ),
                      ],
                    ),
                  ),
                  const Icon(Icons.chevron_right, color: AppColors.muted),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _TradeSegment extends StatelessWidget {
  const _TradeSegment({
    required this.trades,
    required this.selected,
    required this.onSelected,
  });

  final List<String> trades;
  final String selected;
  final ValueChanged<String> onSelected;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: AppColors.page,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Padding(
        padding: const EdgeInsets.all(3),
        child: Row(
          children: [
            for(final trade in trades)
              Expanded(
                child: _PressScale(
                  child: Material(
                    color: trade == selected ? AppColors.surface : Colors.transparent,
                    borderRadius: BorderRadius.circular(9),
                    elevation: trade == selected ? 1 : 0,
                    shadowColor: const Color(0x33000000),
                    child: InkWell(
                      onTap: () {
                        onSelected(trade);
                      },
                      borderRadius: BorderRadius.circular(9),
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(minHeight: 44),
                        child: Center(
                          child: Text(
                            trade,
                            style: TextStyle(
                              fontFamily: 'GeneralSans',
                              fontSize: 14,
                              fontWeight: trade == selected
                                  ? FontWeight.w700
                                  : FontWeight.w500,
                              letterSpacing: -0.2,
                              color: AppColors.ink,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _JoinContinue extends StatelessWidget {
  const _JoinContinue({required this.label, required this.onPressed});

  final String label;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final button = SizedBox(
      height: 50,
      child: FilledButton(
        onPressed: onPressed,
        style: FilledButton.styleFrom(
          backgroundColor: AppColors.blue,
          disabledBackgroundColor: AppColors.line,
          foregroundColor: AppColors.surface,
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
          textStyle: const TextStyle(
            fontFamily: 'GeneralSans',
            fontSize: 17,
            fontWeight: FontWeight.w600,
            letterSpacing: -0.3,
          ),
        ),
        child: Text(label),
      ),
    );
    if(onPressed == null) {
      return button;
    }
    return _PressScale(child: button);
  }
}

const _pickupStatuses = {'ASSIGNED', 'EN_ROUTE', 'TRANSFER_EN_ROUTE'};
const _hospitalStatuses = {'PICKED_UP', 'EN_ROUTE_HOSPITAL'};

String _peopleLabel(int? count) {
  if(count == null) {
    return 'people count not sent';
  }
  if(count >= 4) {
    return '4+ people';
  }
  return count == 1 ? '1 person' : '$count people';
}

List<String> _driverDetailLines(EmergencyCall call, {required bool atHospital}) {
  final lines = <String>[];
  if(atHospital) {
    final name = call.hospitalName?.trim() ?? '';
    final address = call.hospitalAddress?.trim() ?? '';
    if(name.isEmpty && address.isEmpty) {
      lines.add('No hospital address came with this call.');
    }
    else if(address.isEmpty) {
      lines.add(name);
    }
    else if(name.isEmpty || address.contains(name)) {
      lines.add(address);
    }
    else {
      lines.add('$name, $address');
    }
    lines.add('Patient is on board');
  }
  else {
    lines.add(call.pickupAddress ?? 'The caller didn\'t share an address.');
    lines.add('${_peopleLabel(call.peopleCount)} still waiting');
  }
  lines.add(call.emergencyDescription ?? 'Emergency');
  final extra = call.additionalDetails?.trim() ?? '';
  if(extra.isNotEmpty) {
    lines.add(extra);
  }
  if(!atHospital) {
    lines.add(
      call.callerPhone == null
          ? 'The caller didn\'t share a phone number.'
          : 'Caller ${call.callerPhone}',
    );
  }
  return lines;
}

class _DriverOfferCard extends StatefulWidget {
  const _DriverOfferCard({super.key, required this.offer});

  final EmergencyCall offer;

  @override
  State<_DriverOfferCard> createState() => _DriverOfferCardState();
}

class _DriverOfferCardState extends State<_DriverOfferCard>
    with SingleTickerProviderStateMixin {
  late final AnimationController entrance = AnimationController.unbounded(
    vsync: this,
  );
  var started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if(started) {
      return;
    }
    started = true;
    if(MediaQuery.disableAnimationsOf(context)) {
      entrance.value = 1;
      return;
    }
    entrance.animateWith(SpringSimulation(_offerSpring, 0, 1, 0));
  }

  @override
  void dispose() {
    entrance.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<EmergencyRequestState>();
    final offer = widget.offer;
    final busy = state.driverLoading;
    final name = offer.callerName?.trim() ?? '';
    final people = offer.peopleCount;
    final address = offer.pickupAddress?.trim() ?? '';
    final notes = offer.additionalDetails?.trim() ?? '';
    final minutes = state.driverOfferMinutes;
    final km = state.driverOfferKm;
    final String etaText;
    if(state.driverOfferRouteLoading) {
      etaText = 'Checking the route';
    }
    else if(minutes != null) {
      etaText = '$minutes min';
    }
    else {
      etaText = 'ETA unavailable';
    }
    final kmText = km == null ? '' : '${km.toStringAsFixed(1)} km';
    final tripStyle = Theme.of(context).textTheme.bodyMedium?.copyWith(
      color: AppColors.muted,
    );

    final card = Container(
      key: const Key('driver-offer-card'),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(AppRadius.lg),
        boxShadow: const [
          BoxShadow(
            color: Color(0x2917212F),
            blurRadius: 24,
            offset: Offset(0, 10),
          ),
        ],
      ),
      child: Material(
        color: AppColors.surface,
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadius.lg),
          side: BorderSide(color: AppColors.line.withValues(alpha: 0.6)),
        ),
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.space4),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const CircleAvatar(
                    radius: 26,
                    backgroundColor: AppColors.blue,
                    child: Icon(
                      Icons.person,
                      color: AppColors.surface,
                      size: 24,
                    ),
                  ),
                  const SizedBox(width: AppSpacing.space3),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          name.isEmpty ? 'Caller' : name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.headlineSmall
                              ?.copyWith(color: AppColors.ink),
                        ),
                        Text(
                          offer.emergencyDescription ?? 'Emergency',
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.bodyMedium
                              ?.copyWith(
                                color: AppColors.ink,
                                fontWeight: FontWeight.w500,
                              ),
                        ),
                        const SizedBox(height: AppSpacing.space1),
                        Row(
                          children: [
                            const Icon(
                              Icons.schedule_rounded,
                              size: 14,
                              color: AppColors.muted,
                            ),
                            const SizedBox(width: AppSpacing.space1),
                            Flexible(
                              child: Text(
                                etaText,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: tripStyle,
                              ),
                            ),
                            if(kmText.isNotEmpty) ...[
                              const SizedBox(width: AppSpacing.space2),
                              const Icon(
                                Icons.route_rounded,
                                size: 14,
                                color: AppColors.muted,
                              ),
                              const SizedBox(width: AppSpacing.space1),
                              Text(
                                kmText,
                                maxLines: 1,
                                style: tripStyle,
                              ),
                            ],
                          ],
                        ),
                      ],
                    ),
                  ),
                  if(people != null) ...[
                    const SizedBox(width: AppSpacing.space3),
                    Semantics(
                      label: _peopleLabel(people),
                      excludeSemantics: true,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: AppSpacing.space3,
                          vertical: AppSpacing.space1,
                        ),
                        decoration: BoxDecoration(
                          color: AppColors.blue,
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(
                              Icons.group_rounded,
                              color: AppColors.surface,
                              size: 16,
                            ),
                            const SizedBox(width: AppSpacing.space1),
                            Text(
                              people >= 4 ? '4+' : '$people',
                              style: Theme.of(context).textTheme.labelLarge
                                  ?.copyWith(color: AppColors.surface),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ],
              ),
              const SizedBox(height: AppSpacing.space2),
              _OfferDisclosure(
                label: 'Location',
                body: address.isEmpty
                    ? 'The caller didn\'t share an address.'
                    : address,
              ),
              const Divider(height: 1, color: AppColors.line),
              _OfferDisclosure(
                label: 'Notes',
                body: notes.isEmpty ? 'N/A' : notes,
              ),
              const SizedBox(height: AppSpacing.space3),
              Row(
                children: [
                  Expanded(
                    child: _PressScale(
                      child: _SecondaryButton(
                        label: 'Decline',
                        onPressed: busy ? null : state.declineDriverOffer,
                      ),
                    ),
                  ),
                  const SizedBox(width: AppSpacing.space3),
                  Expanded(
                    child: _ActionButton(
                      label: 'Accept',
                      onPressed: busy ? null : state.acceptDriverOffer,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );

    return AnimatedBuilder(
      animation: entrance,
      builder: (context, child) {
        final value = entrance.value;
        final scale = value > 1 ? value : 0.92 + 0.08 * value;
        return Opacity(
          opacity: value.clamp(0.0, 1.0),
          child: Transform.scale(
            key: const Key('driver-offer-entrance'),
            scale: scale,
            child: child,
          ),
        );
      },
      child: card,
    );
  }
}

class _OfferDisclosure extends StatefulWidget {
  const _OfferDisclosure({required this.label, required this.body});

  final String label;
  final String body;

  @override
  State<_OfferDisclosure> createState() => _OfferDisclosureState();
}

class _OfferDisclosureState extends State<_OfferDisclosure>
    with SingleTickerProviderStateMixin {
  late final AnimationController reveal = AnimationController.unbounded(
    vsync: this,
  );
  var open = false;

  @override
  void dispose() {
    reveal.dispose();
    super.dispose();
  }

  void toggle() {
    setState(() {
      open = !open;
    });
    final target = open ? 1.0 : 0.0;
    if(MediaQuery.disableAnimationsOf(context)) {
      reveal.value = target;
      return;
    }
    reveal
        .animateWith(
          SpringSimulation(_settleSpring, reveal.value, target, reveal.velocity),
        )
        .then((_) {
          if(mounted) {
            reveal.value = open ? 1 : 0;
          }
        });
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        InkWell(
          onTap: toggle,
          borderRadius: BorderRadius.circular(AppRadius.sm),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 48),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    widget.label,
                    style: Theme.of(context).textTheme.labelLarge?.copyWith(
                      color: AppColors.ink,
                    ),
                  ),
                ),
                AnimatedBuilder(
                  animation: reveal,
                  builder: (context, child) {
                    return Transform.rotate(
                      angle: math.pi * reveal.value.clamp(0.0, 1.0),
                      child: child,
                    );
                  },
                  child: Icon(
                    Icons.keyboard_arrow_down_rounded,
                    color: AppColors.muted,
                    semanticLabel: open
                        ? 'Hide ${widget.label.toLowerCase()}'
                        : 'Show ${widget.label.toLowerCase()}',
                  ),
                ),
              ],
            ),
          ),
        ),
        AnimatedBuilder(
          animation: reveal,
          builder: (context, child) {
            final shown = reveal.value.clamp(0.0, 1.0);
            if(shown <= 0) {
              return const SizedBox.shrink();
            }
            return ClipRect(
              child: Align(
                alignment: Alignment.topLeft,
                heightFactor: shown,
                child: child,
              ),
            );
          },
          child: Padding(
            padding: const EdgeInsets.only(bottom: AppSpacing.space3),
            child: Text(
              widget.body,
              style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                color: AppColors.ink,
                height: 1.35,
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _DriverJobScreen extends StatefulWidget {
  const _DriverJobScreen();

  @override
  State<_DriverJobScreen> createState() => _DriverJobScreenState();
}

class _DriverJobScreenState extends State<_DriverJobScreen> {
  Future<void> confirmDropoff(EmergencyRequestState state) async {
    final sent = await state.sendDriverUpdate('dropoff');
    if(!mounted || !sent) {
      return;
    }

    showDialog<void>(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          title: const Text('Patient dropped off'),
          content: const Text('This ambulance is free again.'),
          actions: [
            TextButton(
              onPressed: () {
                Navigator.of(dialogContext).pop();
              },
              child: const Text('OK'),
            ),
          ],
        );
      },
    );
  }

  Future<void> confirmUnavailable(EmergencyRequestState state) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          title: const Text('Mark this ambulance unavailable?'),
          content: const Text(
            'This ambulance becomes unavailable and the nearest free ambulance takes this call.',
          ),
          actions: [
            TextButton(
              onPressed: () {
                Navigator.of(dialogContext).pop(false);
              },
              child: const Text('Cancel'),
            ),
            TextButton(
              onPressed: () {
                Navigator.of(dialogContext).pop(true);
              },
              child: const Text('Mark as unavailable'),
            ),
          ],
        );
      },
    );
    if(confirmed != true || !mounted) {
      return;
    }

    await state.reassignDriverRequest();
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<EmergencyRequestState>();
    if(state.driverId == null) {
      return const _HomeScreen();
    }

    final call = state.driverCall;
    final offer = call == null ? state.driverOffer : null;
    final atPickup = _pickupStatuses.contains(call?.status);
    final toHospital = _hospitalStatuses.contains(call?.status);
    final atDropoff = call?.status == 'ARRIVED';
    final String title;
    if(offer != null) {
      title = state.driverAmbulanceLabel ?? 'Ambulance';
    }
    else if(call == null) {
      title = 'No active call';
    }
    else if(atPickup) {
      title = 'Pickup';
    }
    else if(toHospital) {
      title = 'To hospital';
    }
    else if(atDropoff) {
      title = 'Drop-off';
    }
    else {
      title = 'Active call';
    }
    final status = state.driverAmbulanceStatus ?? 'UNKNOWN';
    final statusColor = switch(status) {
      'BUSY' => AppColors.blue,
      'FREE' => AppColors.green,
      _ => AppColors.orange,
    };
    final busy = state.driverLoading;
    final groundOpacity = offer == null ? 1.0 : 0.4;

    final below = Opacity(
            opacity: groundOpacity,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                const SizedBox(height: AppSpacing.space3),
                Text(
                  state.driverAmbulanceLabel ?? 'Ambulance',
                  style: Theme.of(context).textTheme.labelLarge,
                ),
                const SizedBox(height: AppSpacing.space2),
                Align(
                  alignment: Alignment.centerLeft,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: AppSpacing.space3,
                      vertical: AppSpacing.space1,
                    ),
                    decoration: BoxDecoration(
                      color: statusColor,
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      status,
                      style: Theme.of(context).textTheme.labelSmall
                          ?.copyWith(color: AppColors.surface),
                    ),
                  ),
                ),
                if(offer == null) ...[
                  const SizedBox(height: AppSpacing.space3),
                  Text(
                    'Details',
                    style: Theme.of(context).textTheme.headlineSmall,
                  ),
                  const SizedBox(height: AppSpacing.space2),
                ],
                if(call == null && offer == null)
                  Text(
                    state.driverOfferNotice ?? 'No call on this ambulance.',
                    style: Theme.of(context).textTheme.bodyLarge,
                  ),
                if(call != null)
                  for(final line in _driverDetailLines(
                    call,
                    atHospital: toHospital || atDropoff,
                  ))
                    Text(
                      line,
                      style: Theme.of(context).textTheme.bodyLarge,
                    ),
                if(state.driverError != null) ...[
                  const SizedBox(height: AppSpacing.space4),
                  _ErrorNotice(message: state.driverError!),
                ],
                const SizedBox(height: AppSpacing.space5),
                if(atPickup)
                  _ActionButton(
                    label: 'Picked up',
                    onPressed: busy
                        ? null
                        : () {
                            state.sendDriverUpdate('pickup');
                          },
                  ),
                if(toHospital)
                  _ActionButton(
                    label: 'Reached the hospital',
                    onPressed: busy
                        ? null
                        : () {
                            state.sendDriverUpdate('hospital');
                          },
                  ),
                if(atDropoff)
                  _ArrivalSwipe(
                    onConfirmed: () {
                      confirmDropoff(state);
                    },
                  ),
                if(call == null && status == 'FREE')
                  _SecondaryButton(
                    label: 'Mark as unavailable',
                    onPressed: state.markDriverUnavailable,
                  ),
                if(call == null && status == 'UNAVAILABLE')
                  _SecondaryButton(
                    label: 'Mark as available',
                    onPressed: state.markDriverAvailable,
                  ),
                if(atPickup || toHospital) ...[
                  const SizedBox(height: AppSpacing.space3),
                  _SecondaryButton(
                    label: 'Mark as unavailable',
                    onPressed: busy
                        ? null
                        : () {
                            confirmUnavailable(state);
                          },
                  ),
                ],
                const SizedBox(height: AppSpacing.space3),
                _SecondaryButton(
                  label: 'Refresh',
                  onPressed: state.loadDriverPortal,
                ),
                const SizedBox(height: AppSpacing.space3),
                _SecondaryButton(
                  label: 'Sign out',
                  onPressed: state.signOutDriver,
                ),
              ],
            ),
          );

    return _FlowFrame(
      title: title,
      groundOpacity: groundOpacity,
      onBack: () {
        state.goTo(EmergencyScreen.login);
      },
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if(offer != null)
            _DriverOfferCard(
              key: ValueKey(offer.requestId),
              offer: offer,
            ),
          Opacity(
            key: const Key('driver-trip-map'),
            opacity: groundOpacity,
            child: const _TripMap(),
          ),
          below,
        ],
      ),
    );
  }
}

class _HomeScreen extends StatelessWidget {
  const _HomeScreen();

  @override
  Widget build(BuildContext context) {
    final state = context.watch<EmergencyRequestState>();
    final tracked = state.openTrackingBookings;
    return _FlowFrame(
      plainChrome: true,
      title: state.homeTitle,
      onTitle: () {
        state.goTo(EmergencyScreen.homeLocation);
      },
      tab: _UserTab.home,
      child: _SoftArrive(
        child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('How can we help?', style: _largeTitle(context)),
          const SizedBox(height: AppSpacing.space4),
          _PressScale(
            child: _ChoiceCard(
              quiet: true,
              homeStyle: true,
              emphasis: true,
              icon: Icons.emergency_rounded,
              title: 'Emergency help',
              subtitle: 'Request an ambulance for a medical emergency.',
              color: AppColors.red,
              onTap: () {
                state.goTo(EmergencyScreen.emergencyType);
              },
            ),
          ),
          const SizedBox(height: AppSpacing.space5),
          _PressScale(
            child: _ChoiceCard(
              quiet: true,
              homeStyle: true,
              icon: Icons.search,
              title: 'Find a service provider',
              subtitle:
                  'Plumber, electrician, or carpenter.',
              color: AppColors.green,
              onTap: () {
                state.goTo(EmergencyScreen.services);
              },
            ),
          ),
          if(tracked.isNotEmpty) ...[
            const SizedBox(height: AppSpacing.space5),
            _HomeTrackingCarousel(items: tracked),
          ],
        ],
        ),
      ),
    );
  }
}

const _ambulanceTrackingColor = Color(0xFFA6051A);
const _workerTrackingColor = Color(0xFF00594F);

class _HomeTrackingCarousel extends StatefulWidget {
  const _HomeTrackingCarousel({required this.items});

  final List<HomeTrackingItem> items;

  @override
  State<_HomeTrackingCarousel> createState() => _HomeTrackingCarouselState();
}

class _HomeTrackingCarouselState extends State<_HomeTrackingCarousel> {
  final _pages = PageController();
  Timer? _ticker;
  var _ticks = 0;
  var _page = 0;

  @override
  void initState() {
    super.initState();
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      _ticks += 1;
      if(_ticks % 15 == 0) {
        unawaited(context.read<EmergencyRequestState>().refreshOpenBookings());
      }
      setState(() {});
    });
  }

  @override
  void dispose() {
    _ticker?.cancel();
    _pages.dispose();
    super.dispose();
  }

  List<(String?, String)> _slots(HomeTrackingItem item, DateTime now) {
    final call = item.call;
    if(call != null) {
      final ambulance = call.assignment;
      if(ambulance == null) {
        return [
          ('Driver name', 'Waiting for a driver'),
          ('Amb label', ''),
          ('ETA', ''),
          ('Driver Phone', ''),
        ];
      }
      final name = ambulance.driverName?.trim() ?? '';
      if(item.hospitalLeg) {
        return [
          ('Driver name', name),
          ('Amb label', ambulance.label),
          ('ETA', 'Going to the hospital'),
          (null, call.hospitalName?.trim() ?? ''),
        ];
      }
      final seconds = item.secondsLeft(now);
      return [
        ('Driver name', name),
        ('Amb label', ambulance.label),
        (
          'ETA',
          seconds == null
              ? ''
              : seconds > 0
                  ? 'Here in $seconds seconds'
                  : 'At your location',
        ),
        ('Driver Phone', ambulance.driverPhone?.trim() ?? ''),
      ];
    }
    final booking = item.booking!;
    if(booking.status == 'PENDING') {
      return [
        ('Worker Name', 'Waiting for a worker'),
        ('Job Type', ''),
        ('ETA', ''),
        ('Worker Phone', ''),
      ];
    }
    return [
      ('Worker Name', booking.providerName?.trim() ?? ''),
      ('Job Type', booking.specialisationName?.trim() ?? item.trade ?? ''),
      ('ETA', 'ETA unavailable'),
      ('Worker Phone', booking.providerPhone?.trim() ?? ''),
    ];
  }

  Widget _slot(HomeTrackingItem item, int index, (String?, String) slot) {
    const white = Colors.white;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          height: 20,
          child: slot.$1 == null
              ? null
              : Text(
                  slot.$1!,
                  style: const TextStyle(
                    fontFamily: 'GeneralSans',
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: white,
                  ),
                ),
        ),
        const SizedBox(height: AppSpacing.space2),
        Expanded(
          child: Align(
            alignment: Alignment.centerLeft,
            child: Text(
            slot.$2,
            key: ValueKey('tracking-value-${item.id}-$index'),
            textAlign: TextAlign.left,
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontFamily: 'GeneralSans',
              fontSize: 16,
              fontWeight: FontWeight.w500,
              color: white,
            ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _dots(int current) {
    if(widget.items.length < 2) {
      return const SizedBox.shrink();
    }
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        for(var index = 0; index < widget.items.length; index++)
          Container(
            key: ValueKey('tracking-dot-$index'),
            width: 8,
            height: 8,
            margin: const EdgeInsets.symmetric(horizontal: 4),
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: index == current ? Colors.white : Colors.transparent,
              border: Border.all(color: Colors.white, width: 1.5),
            ),
          ),
      ],
    );
  }

  Widget _card(HomeTrackingItem item, int current, DateTime now) {
    final slots = _slots(item, now);
    return Material(
      key: ValueKey('tracking-card-${item.id}'),
      color: item.isAmbulance ? _ambulanceTrackingColor : _workerTrackingColor,
      borderRadius: BorderRadius.circular(AppRadius.lg),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () {
          unawaited(context.read<EmergencyRequestState>().openTrackedBooking(item));
        },
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.space4),
          child: Column(
            children: [
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.start,
                  children: [
                    for(final row in [0, 2]) ...[
                      if(row == 2) const SizedBox(height: AppSpacing.space5),
                      Expanded(
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(child: _slot(item, row, slots[row])),
                            const SizedBox(width: AppSpacing.space3),
                            Expanded(child: _slot(item, row + 1, slots[row + 1])),
                          ],
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: AppSpacing.space3),
              _dots(current),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final items = widget.items;
    final current = _page.clamp(0, items.length - 1);
    final now = DateTime.now();
    final height = (MediaQuery.sizeOf(context).height * 0.36).clamp(250.0, 340.0);
    return SizedBox(
      key: const Key('home-tracking'),
      height: height,
      child: PageView.builder(
        controller: _pages,
        itemCount: items.length,
        onPageChanged: (page) {
          setState(() {
            _page = page;
          });
        },
        itemBuilder: (context, index) => _card(items[index], current, now),
      ),
    );
  }
}

class _HomeLocationScreen extends StatefulWidget {
  const _HomeLocationScreen();

  @override
  State<_HomeLocationScreen> createState() => _HomeLocationScreenState();
}

class _HomeLocationScreenState extends State<_HomeLocationScreen> {
  final _addressController = TextEditingController();
  var _busy = false;
  String? _message;

  @override
  void dispose() {
    _addressController.dispose();
    super.dispose();
  }

  Future<void> _saveTyped() async {
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      final state = context.read<EmergencyRequestState>();
      final place = await state.lookupAddress(_addressController.text);
      if(!mounted) {
        return;
      }
      if(place == null) {
        setState(() {
          _message = 'That address was not found.';
        });
        return;
      }
      await state.saveHomePlace(
        address: place.address,
        latitude: place.latitude,
        longitude: place.longitude,
      );
      state.goTo(EmergencyScreen.home);
    } catch (_) {
      if(!mounted) {
        return;
      }
      setState(() {
        _message = 'The address lookup did not finish. Try again.';
      });
    } finally {
      if(mounted) {
        setState(() {
          _busy = false;
        });
      }
    }
  }

  Future<void> _saveDevice() async {
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      final state = context.read<EmergencyRequestState>();
      final place = await state.locateDevice();
      if(!mounted) {
        return;
      }
      if(place == null) {
        setState(() {
          _message = state.locationProblem;
        });
        return;
      }
      await state.saveHomePlace(
        address: place.address,
        latitude: place.latitude,
        longitude: place.longitude,
      );
      state.goTo(EmergencyScreen.home);
    } catch (_) {
      if(!mounted) {
        return;
      }
      setState(() {
        _message = 'Your location could not be read. Type the address instead.';
      });
    } finally {
      if(mounted) {
        setState(() {
          _busy = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<EmergencyRequestState>();
    return _FlowFrame(
      plainChrome: true,
      title: 'Your location',
      onBack: () {
        state.goTo(EmergencyScreen.home);
      },
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Where are you?', style: _sectionTitle(context)),
          const SizedBox(height: AppSpacing.space4),
          _ActionButton(
            label: 'Find my location',
            onPressed: _busy ? null : _saveDevice,
          ),
          const SizedBox(height: AppSpacing.space4),
          TextField(
            controller: _addressController,
            decoration: const InputDecoration(
              labelText: 'Address',
              border: OutlineInputBorder(),
            ),
            textInputAction: TextInputAction.done,
            onSubmitted: (_) {
              if(!_busy) {
                _saveTyped();
              }
            },
          ),
          const SizedBox(height: AppSpacing.space3),
          _SecondaryButton(
            label: 'Use this address',
            onPressed: _busy ? null : _saveTyped,
          ),
          if(_message != null) ...[
            const SizedBox(height: AppSpacing.space4),
            _ErrorNotice(message: _message!),
          ],
          const SizedBox(height: AppSpacing.space5),
          _providerSectionLabel(context, 'SAVED LOCATIONS'),
          const SizedBox(height: AppSpacing.space2),
          if(state.homePlaces.isEmpty)
            Text(
              'No saved locations yet.',
              style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                color: AppColors.muted,
                height: 1.4,
              ),
            )
          else
            _InsetGroup(
              children: [
                for(final place in state.homePlaces)
                  _InsetRow(
                    label: place.address,
                    onPressed: () {
                      state.selectHomePlace(place);
                      state.goTo(EmergencyScreen.home);
                    },
                  ),
              ],
            ),
        ],
      ),
    );
  }
}

class _EmergencyTypeScreen extends StatelessWidget {
  const _EmergencyTypeScreen();

  @override
  Widget build(BuildContext context) {
    return _FlowFrame(
      emergency: true,
      plainChrome: true,
      title: 'Emergency help',
      tab: _UserTab.emergency,
      onBack: () {
        context.read<EmergencyRequestState>().goTo(EmergencyScreen.home);
      },
      child: _SoftArrive(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('What do you need?', style: _largeTitle(context)),
            const SizedBox(height: AppSpacing.space4),
            _PressScale(
              child: _ChoiceCard(
                quiet: true,
                emphasis: true,
                icon: Icons.local_hospital_rounded,
                title: 'Ambulance',
                subtitle: 'Medical emergency, accident, or injury.',
                color: AppColors.red,
                onTap: () {
                  context.read<EmergencyRequestState>().goTo(
                    EmergencyScreen.emergencyLocation,
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _EmergencyLocationScreen extends StatefulWidget {
  const _EmergencyLocationScreen();

  @override
  State<_EmergencyLocationScreen> createState() =>
      _EmergencyLocationScreenState();
}

class _EmergencyLocationScreenState extends State<_EmergencyLocationScreen> {
  static const _openCenter = LatLng(24.8600, 67.0100);
  final _mapController = MapController();
  final _addressController = TextEditingController();
  var _busy = false;
  String? _message;

  @override
  void dispose() {
    _mapController.dispose();
    _addressController.dispose();
    super.dispose();
  }

  void _useHomeLocation() {
    final state = context.read<EmergencyRequestState>();
    final latitude = state.homeLatitude;
    final longitude = state.homeLongitude;
    final address = state.homeAddress;
    if(latitude == null || longitude == null || address == null) {
      setState(() {
        _message = 'Set a location from the home address first.';
      });
      return;
    }
    _dropPin(state, latitude: latitude, longitude: longitude, address: address);
  }

  Future<void> _useDeviceLocation() async {
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      final state = context.read<EmergencyRequestState>();
      final place = await state.locateDevice();
      if(!mounted) {
        return;
      }
      if(place == null) {
        setState(() {
          _message = state.locationProblem;
        });
        return;
      }
      _dropPin(
        state,
        latitude: place.latitude,
        longitude: place.longitude,
        address: place.address,
      );
    } catch (_) {
      if(!mounted) {
        return;
      }
      setState(() {
        _message = 'Your location could not be read. Type the address instead.';
      });
    } finally {
      if(mounted) {
        setState(() {
          _busy = false;
        });
      }
    }
  }

  Future<void> _lookupAddress() async {
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      final state = context.read<EmergencyRequestState>();
      final place = await state.lookupAddress(_addressController.text);
      if(!mounted) {
        return;
      }
      if(place == null) {
        setState(() {
          _message = 'That address was not found.';
        });
        return;
      }
      _dropPin(
        state,
        latitude: place.latitude,
        longitude: place.longitude,
        address: place.address,
      );
    } catch (_) {
      if(!mounted) {
        return;
      }
      setState(() {
        _message = 'The address lookup did not finish. Try again.';
      });
    } finally {
      if(mounted) {
        setState(() {
          _busy = false;
        });
      }
    }
  }

  void _dropPin(
    EmergencyRequestState state, {
    required double latitude,
    required double longitude,
    required String address,
  }) {
    state.setEmergencyPin(
      latitude: latitude,
      longitude: longitude,
      address: address,
    );
    _mapController.move(LatLng(latitude, longitude), 16);
    setState(() {
      _message = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<EmergencyRequestState>();
    final pin = state.pinLatitude == null || state.pinLongitude == null
        ? null
        : LatLng(state.pinLatitude!, state.pinLongitude!);

    return _FlowFrame(
      emergency: true,
      title: 'Location',
      onBack: () {
        context.read<EmergencyRequestState>().goTo(
          EmergencyScreen.emergencyType,
        );
      },
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Where is the emergency?',
            style: _largeTitle(context),
          ),
          const SizedBox(height: AppSpacing.space4),
          Container(
            height: 220,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: AppColors.red, width: 2),
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(14),
              child: FlutterMap(
              mapController: _mapController,
              options: MapOptions(
                initialCenter: pin ?? _openCenter,
                initialZoom: pin == null ? 12 : 16,
              ),
              children: [
                TileLayer(
                  urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
                  userAgentPackageName: 'com.madadplus.madad_plus_mobile',
                  tileProvider: Platform.environment['FLUTTER_TEST'] == 'true'
                      ? _TestTileProvider()
                      : NetworkTileProvider(),
                ),
                if(pin != null)
                  MarkerLayer(
                    markers: [
                      Marker(
                        point: pin,
                        width: 40,
                        height: 40,
                        child: const Icon(
                          Icons.location_on,
                          color: AppColors.red,
                          size: 40,
                        ),
                      ),
                    ],
                  ),
              ],
            ),
            ),
          ),
          const SizedBox(height: AppSpacing.space4),
          _PressScale(
            child: _ActionButton(
              label: 'Find my location',
              emergency: true,
              onPressed: _busy ? null : _useDeviceLocation,
            ),
          ),
          const SizedBox(height: AppSpacing.space3),
          _PressScale(
            child: _SecondaryButton(
              label: 'Use my current location',
              onPressed: _busy ? null : _useHomeLocation,
            ),
          ),
          const SizedBox(height: AppSpacing.space4),
          TextField(
            controller: _addressController,
            decoration: _emergencyField(label: 'Address'),
            textInputAction: TextInputAction.search,
            onSubmitted: (_) {
              if(!_busy) {
                _lookupAddress();
              }
            },
          ),
          const SizedBox(height: AppSpacing.space3),
          _PressScale(
            child: _ActionButton(
              label: 'Show on map',
              onPressed: _busy ? null : _lookupAddress,
            ),
          ),
          if(_message != null) ...[
            const SizedBox(height: AppSpacing.space4),
            _ErrorNotice(message: _message!),
          ],
          const SizedBox(height: AppSpacing.space5),
          _PressScale(
            child: _ActionButton(
              label: 'CONTINUE',
              emergency: true,
              onPressed: pin == null
                  ? null
                  : () {
                      state.goTo(EmergencyScreen.emergencySpeak);
                    },
            ),
          ),
        ],
      ),
    );
  }
}

class _TestTileProvider extends TileProvider {
  static final Uint8List _pixel = Uint8List.fromList(const [
    0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, 0x0D,
    0x49, 0x48, 0x44, 0x52, 0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
    0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4, 0x89, 0x00, 0x00, 0x00,
    0x0A, 0x49, 0x44, 0x41, 0x54, 0x78, 0x9C, 0x63, 0x00, 0x01, 0x00, 0x00,
    0x05, 0x00, 0x01, 0x0D, 0x0A, 0x2D, 0xB4, 0x00, 0x00, 0x00, 0x00, 0x49,
    0x45, 0x4E, 0x44, 0xAE, 0x42, 0x60, 0x82,
  ]);

  @override
  ImageProvider getImage(TileCoordinates coordinates, TileLayer options) {
    return MemoryImage(_pixel);
  }
}

class _ReconnectingScreen extends StatelessWidget {
  const _ReconnectingScreen({required this.notice});

  final bool notice;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.soft,
      body: SafeArea(
        child: Stack(
          children: [
            Positioned.fill(
              child: Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const CircularProgressIndicator(color: AppColors.red),
                    const SizedBox(height: AppSpacing.space4),
                    Text(
                      'reconnecting....',
                      style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                        color: AppColors.muted,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            if(notice)
              Positioned.fill(
                child: ColoredBox(
                  color: const Color(0x6617212F),
                  child: Center(
                    child: _SoftArrive(
                      child: Semantics(
                        liveRegion: true,
                        child: Container(
                          margin: const EdgeInsets.symmetric(
                            horizontal: AppSpacing.space6,
                          ),
                          padding: const EdgeInsets.all(AppSpacing.space5),
                          decoration: BoxDecoration(
                            color: AppColors.surface,
                            borderRadius: BorderRadius.circular(14),
                          ),
                          child: Text(
                            'offline, switching to offline mode',
                            textAlign: TextAlign.center,
                            style: Theme.of(context).textTheme.labelLarge
                                ?.copyWith(
                                  color: AppColors.ink,
                                  fontWeight: FontWeight.w600,
                                ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _OfflineScreen extends StatefulWidget {
  const _OfflineScreen();

  @override
  State<_OfflineScreen> createState() => _OfflineScreenState();
}

class _OfflineScreenState extends State<_OfflineScreen> {
  static const _openCenter = LatLng(24.8600, 67.0100);
  final _mapController = MapController();
  var _busy = false;
  String? _message;

  @override
  void dispose() {
    _mapController.dispose();
    super.dispose();
  }

  void _useHomeLocation() {
    final state = context.read<EmergencyRequestState>();
    final latitude = state.homeLatitude;
    final longitude = state.homeLongitude;
    if(latitude == null || longitude == null) {
      setState(() {
        _message = 'Set a location from the home address first.';
      });
      return;
    }
    _dropPin(state, latitude, longitude);
  }

  Future<void> _useDeviceLocation() async {
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      final state = context.read<EmergencyRequestState>();
      final place = await state.locateDevice();
      if(!mounted) {
        return;
      }
      if(place == null) {
        setState(() {
          _message = 'Your location could not be read.';
        });
        return;
      }
      _dropPin(state, place.latitude, place.longitude);
    } catch (_) {
      if(!mounted) {
        return;
      }
      setState(() {
        _message = 'Your location could not be read.';
      });
    } finally {
      if(mounted) {
        setState(() {
          _busy = false;
        });
      }
    }
  }

  void _dropPin(EmergencyRequestState state, double latitude, double longitude) {
    state.setOfflinePin(latitude, longitude);
    _mapController.move(LatLng(latitude, longitude), 16);
    setState(() {
      _message = null;
    });
  }

  Future<void> _call(String phone) async {
    var opened = false;
    try {
      opened = await launchUrl(Uri(scheme: 'tel', path: phone));
    } catch (_) {
      opened = false;
    }
    if(!opened && mounted) {
      setState(() {
        _message = 'The phone app could not be opened.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<EmergencyRequestState>();
    final pin = state.offlinePinLatitude == null || state.offlinePinLongitude == null
        ? null
        : LatLng(state.offlinePinLatitude!, state.offlinePinLongitude!);
    final nearest = state.nearestSavedHospitals();

    return _FlowFrame(
      emergency: true,
      title: 'Location',
      trailing: IconButton(
        icon: const Icon(Icons.refresh_rounded),
        tooltip: 'Retry connection',
        onPressed: state.retryConnection,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Where is the emergency?',
            style: _largeTitle(context),
          ),
          const SizedBox(height: AppSpacing.space4),
          Container(
            height: 220,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: AppColors.red, width: 2),
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(14),
              child: FlutterMap(
                mapController: _mapController,
                options: MapOptions(
                  initialCenter: pin ?? _openCenter,
                  initialZoom: pin == null ? 12 : 16,
                ),
                children: [
                  TileLayer(
                    urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
                    userAgentPackageName: 'com.madadplus.madad_plus_mobile',
                    tileProvider: Platform.environment['FLUTTER_TEST'] == 'true'
                        ? _TestTileProvider()
                        : NetworkTileProvider(),
                  ),
                  if(pin != null)
                    MarkerLayer(
                      markers: [
                        Marker(
                          point: pin,
                          width: 40,
                          height: 40,
                          child: const Icon(
                            Icons.location_on,
                            color: AppColors.red,
                            size: 40,
                          ),
                        ),
                      ],
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(height: AppSpacing.space4),
          _PressScale(
            child: _ActionButton(
              label: 'Find my location',
              emergency: true,
              onPressed: _busy ? null : _useDeviceLocation,
            ),
          ),
          const SizedBox(height: AppSpacing.space3),
          _PressScale(
            child: _SecondaryButton(
              label: 'Use my current location',
              onPressed: _busy ? null : _useHomeLocation,
            ),
          ),
          if(_message != null) ...[
            const SizedBox(height: AppSpacing.space4),
            _ErrorNotice(message: _message!),
          ],
          if(pin != null) ...[
            const SizedBox(height: AppSpacing.space5),
            if(nearest.isEmpty)
              Text(
                'These places are not on this phone yet.',
                style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                  color: AppColors.muted,
                ),
              )
            else
              _InsetGroup(
                children: [
                  for(final row in nearest)
                    _HospitalCallRow(
                      name: row.hospital.name,
                      km: row.km,
                      phone: row.hospital.phone,
                      onCall: _call,
                    ),
                ],
              ),
          ],
        ],
      ),
    );
  }
}

class _HospitalCallRow extends StatelessWidget {
  const _HospitalCallRow({
    required this.name,
    required this.km,
    required this.phone,
    required this.onCall,
  });

  final String name;
  final double km;
  final String? phone;
  final void Function(String phone) onCall;

  @override
  Widget build(BuildContext context) {
    final number = phone?.trim() ?? '';
    return Padding(
      padding: const EdgeInsets.all(AppSpacing.space4),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  name,
                  style: Theme.of(context).textTheme.labelLarge?.copyWith(
                    color: AppColors.ink,
                    fontWeight: FontWeight.w600,
                    height: 1.3,
                  ),
                ),
                const SizedBox(height: AppSpacing.space1),
                Text(
                  '${km.toStringAsFixed(2)} km away',
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    color: AppColors.muted,
                  ),
                ),
              ],
            ),
          ),
          if(number.isNotEmpty) ...[
            const SizedBox(width: AppSpacing.space3),
            _PressScale(
              child: OutlinedButton(
                onPressed: () {
                  onCall(number);
                },
                style: OutlinedButton.styleFrom(
                  foregroundColor: AppColors.blue,
                  side: const BorderSide(color: AppColors.line),
                  minimumSize: const Size(44, 44),
                  shape: const StadiumBorder(),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.call_rounded, size: 18),
                    const SizedBox(width: AppSpacing.space2),
                    Text(number),
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _EmergencySpeakScreen extends StatefulWidget {
  const _EmergencySpeakScreen();

  @override
  State<_EmergencySpeakScreen> createState() => _EmergencySpeakScreenState();
}

class _EmergencySpeakScreenState extends State<_EmergencySpeakScreen> {
  AudioRecorder? _recorder;
  var _recording = false;
  var _sending = false;

  @override
  void dispose() {
    _recorder?.dispose();
    super.dispose();
  }

  Future<void> _toggleRecording() async {
    final state = context.read<EmergencyRequestState>();
    if(EmergencyRequestState.geminiApiKey.isEmpty) {
      state.typeDetailsInstead();
      return;
    }
    if(_sending) {
      return;
    }

    try {
      if(_recording) {
        final path = await _recorder?.stop();
        setState(() {
          _recording = false;
          _sending = true;
        });
        if(path == null) {
          if(mounted) {
            context.read<EmergencyRequestState>().typeDetailsInstead();
          }
          return;
        }
        final bytes = await File(path).readAsBytes();
        if(!mounted) {
          return;
        }
        await context.read<EmergencyRequestState>().submitSpeech(bytes);
        return;
      }

      final recorder = _recorder ?? AudioRecorder();
      _recorder = recorder;
      final allowed = await recorder.hasPermission();
      if(!allowed) {
        if(mounted) {
          context.read<EmergencyRequestState>().typeDetailsInstead();
        }
        return;
      }
      await recorder.start(
        const RecordConfig(),
        path: '${Directory.systemTemp.path}${Platform.pathSeparator}madad-emergency.m4a',
      );
      if(!mounted) {
        return;
      }
      setState(() {
        _recording = true;
      });
    } catch (_) {
      if(mounted) {
        context.read<EmergencyRequestState>().typeDetailsInstead();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return _FlowFrame(
      emergency: true,
      title: 'What happened',
      onBack: () {
        context.read<EmergencyRequestState>().goTo(
          EmergencyScreen.emergencyLocation,
        );
      },
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Speak in English or Urdu',
            style: _largeTitle(context),
          ),
          const SizedBox(height: AppSpacing.space6),
          Center(
            child: _PressScale(
              child: _RecordCircle(
                recording: _recording,
                onPressed: _sending ? null : _toggleRecording,
              ),
            ),
          ),
          if(_sending) ...[
            const SizedBox(height: AppSpacing.space4),
            Text(
              'Sending the recording.',
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodyLarge
                  ?.copyWith(color: AppColors.muted),
            ),
          ],
          const SizedBox(height: AppSpacing.space6),
          _PressScale(
            child: _ActionButton(
              label: 'Type the details instead',
              onPressed: _sending
                  ? null
                  : () {
                      context.read<EmergencyRequestState>().typeDetailsInstead();
                    },
            ),
          ),
        ],
      ),
    );
  }
}

class _RecordCircle extends StatelessWidget {
  const _RecordCircle({required this.recording, required this.onPressed});

  final bool recording;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final color = onPressed == null ? AppColors.line : AppColors.red;

    return Semantics(
      button: true,
      enabled: onPressed != null,
      label: recording ? 'Stop and send' : 'Record',
      excludeSemantics: true,
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: onPressed,
        child: Container(
          width: 148,
          height: 148,
          padding: const EdgeInsets.all(AppSpacing.space2),
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            border: Border.all(color: color, width: 8),
            boxShadow: [
              BoxShadow(
                color: color.withValues(alpha: 0.28),
                blurRadius: 18,
                offset: const Offset(0, 8),
              ),
            ],
          ),
          child: DecoratedBox(
            decoration: BoxDecoration(shape: BoxShape.circle, color: color),
            child: Center(
              child: recording
                  ? Container(
                      width: 36,
                      height: 36,
                      decoration: BoxDecoration(
                        color: AppColors.surface,
                        borderRadius: BorderRadius.circular(AppRadius.sm),
                      ),
                    )
                  : Text(
                      'Record',
                      style: Theme.of(context).textTheme.labelLarge
                          ?.copyWith(color: AppColors.surface),
                    ),
            ),
          ),
        ),
      ),
    );
  }
}

class _EmergencyDetailsScreen extends StatefulWidget {
  const _EmergencyDetailsScreen();

  @override
  State<_EmergencyDetailsScreen> createState() =>
      _EmergencyDetailsScreenState();
}

class _EmergencyDetailsScreenState extends State<_EmergencyDetailsScreen> {
  late final TextEditingController _detailsController;

  @override
  void initState() {
    super.initState();
    final state = context.read<EmergencyRequestState>();
    _detailsController = TextEditingController(
      text: state.additionalDetails ?? '',
    );
    final notice = state.takeDetailsNotice();
    if(notice != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if(!mounted) {
          return;
        }
        showDialog<void>(
          context: context,
          builder: (dialogContext) {
            return AlertDialog(
              content: Text(notice),
              actions: [
                TextButton(
                  onPressed: () {
                    Navigator.of(dialogContext).pop();
                  },
                  child: const Text('OK'),
                ),
              ],
            );
          },
        );
      });
    }
  }

  @override
  void dispose() {
    _detailsController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<EmergencyRequestState>();
    final ready = state.selectedDetail != null && state.peopleNeedingHelp != null;

    return _FlowFrame(
      emergency: true,
      title: 'Details',
      onBack: () {
        context.read<EmergencyRequestState>().goTo(
          EmergencyScreen.emergencySpeak,
        );
      },
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Tell us only if you can',
            style: _largeTitle(context),
          ),
          const SizedBox(height: AppSpacing.space4),
          Text(
            'WHAT HAPPENED?',
            style: Theme.of(context).textTheme.labelSmall?.copyWith(
              letterSpacing: 0.6,
              fontWeight: FontWeight.w700,
              color: AppColors.red,
            ),
          ),
          const SizedBox(height: AppSpacing.space2),
          Wrap(
            spacing: AppSpacing.space2,
            runSpacing: AppSpacing.space2,
            children: ['Cardiac', 'Accident', 'Injury', 'Medical']
                .map(
                  (detail) => _PressScale(
                    child: _SelectionChip(
                      label: detail,
                      selected: state.selectedDetail == detail,
                      onPressed: () {
                        state.selectDetail(detail);
                      },
                    ),
                  ),
                )
                .toList(),
          ),
          const SizedBox(height: AppSpacing.space4),
          Text(
            'PEOPLE NEEDING HELP',
            style: Theme.of(context).textTheme.labelSmall?.copyWith(
              letterSpacing: 0.6,
              fontWeight: FontWeight.w700,
              color: AppColors.red,
            ),
          ),
          const SizedBox(height: AppSpacing.space2),
          Wrap(
            spacing: AppSpacing.space2,
            runSpacing: AppSpacing.space2,
            children: [1, 2, 3, 4]
                .map(
                  (count) => _PressScale(
                    child: _SelectionChip(
                      label: count == 4 ? '4+' : '$count',
                      selected: state.peopleNeedingHelp == count,
                      onPressed: () {
                        state.selectPeopleNeedingHelp(count);
                      },
                    ),
                  ),
                )
                .toList(),
          ),
          const SizedBox(height: AppSpacing.space4),
          TextField(
            controller: _detailsController,
            minLines: 3,
            maxLines: 4,
            decoration: _emergencyField(
              label: 'Additional details',
              hint: 'Extra information, if you have time',
            ),
            onChanged: state.setAdditionalDetails,
          ),
          const SizedBox(height: AppSpacing.space5),
          _PressScale(
            child: _ActionButton(
              label: 'CONTINUE NOW',
              emergency: true,
              onPressed: ready
                  ? () {
                      state.setAdditionalDetails(_detailsController.text);
                      state.goTo(EmergencyScreen.emergencyConfirm);
                    }
                  : null,
            ),
          ),
        ],
      ),
    );
  }
}

class _EmergencyConfirmScreen extends StatelessWidget {
  const _EmergencyConfirmScreen();

  @override
  Widget build(BuildContext context) {
    final state = context.watch<EmergencyRequestState>();

    return _FlowFrame(
      emergency: true,
      title: 'Confirm request',
      onBack: () {
        state.goTo(EmergencyScreen.emergencyDetails);
      },
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Request ambulance',
            style: _largeTitle(context),
          ),
          const SizedBox(height: AppSpacing.space4),
          _InfoCard(
            title: state.resolvedAddress ?? 'Location',
            subtitle: 'Pinned on the map.',
            icon: Icons.location_on_rounded,
            highlighted: true,
          ),
          const SizedBox(height: AppSpacing.space3),
          _InfoCard(
            title:
                '${state.selectedDetail}\n${state.peopleNeedingHelp == 4 ? '4+' : state.peopleNeedingHelp} person${state.peopleNeedingHelp == 1 ? '' : 's'}',
            subtitle: state.additionalDetails == null ||
                    state.additionalDetails!.isEmpty
                ? 'This goes with your request.'
                : state.additionalDetails!,
            icon: Icons.medical_information_rounded,
          ),
          const SizedBox(height: AppSpacing.space3),
          _InfoCard(
            title: 'Simulated arrival',
            subtitle: 'Dispatch gets a real request. Only the drive is simulated.',
            icon: Icons.timer_outlined,
          ),
          if(state.errorMessage != null) ...[
            const SizedBox(height: AppSpacing.space4),
            _ErrorNotice(message: state.errorMessage!),
          ],
          const SizedBox(height: AppSpacing.space6),
          _PressScale(
            child: _ActionButton(
              label: 'REQUEST NOW',
              emergency: true,
              onPressed: state.requestAmbulance,
            ),
          ),
        ],
      ),
    );
  }
}

class _EmergencySearchScreen extends StatelessWidget {
  const _EmergencySearchScreen();

  @override
  Widget build(BuildContext context) {
    final state = context.watch<EmergencyRequestState>();

    return _FlowFrame(
      emergency: true,
      title: 'Finding help',
      onBack: state.isRequesting ? null : state.reset,
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(
              width: 52,
              height: 52,
              child: CircularProgressIndicator(
                color: AppColors.red,
                strokeWidth: 6,
              ),
            ),
            const SizedBox(height: AppSpacing.space5),
            Text(
              'FINDING HELP NOW',
              textAlign: TextAlign.center,
              style: _largeTitle(context),
            ),
            const SizedBox(height: AppSpacing.space3),
            Text(
              state.isRequesting
                  ? 'Looking for the nearest free ambulance.'
                  : 'Waiting to hear back from dispatch.',
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodyLarge
                  ?.copyWith(color: AppColors.muted),
            ),
            const SizedBox(height: AppSpacing.space5),
            const _DemoNotice(),
          ],
        ),
      ),
    );
  }
}

class _EmergencyAssignedScreen extends StatelessWidget {
  const _EmergencyAssignedScreen();

  @override
  Widget build(BuildContext context) {
    final state = context.watch<EmergencyRequestState>();
    final assignment = state.result!.assignedAmbulance!;

    return _FlowFrame(
      emergency: true,
      title: 'Help assigned',
      onBack: state.reset,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const _StatusPill(label: 'Ambulance found', color: AppColors.green),
          const SizedBox(height: AppSpacing.space3),
          Text(
            'Ambulance is on its way',
            style: Theme.of(context).textTheme.headlineLarge?.copyWith(
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: AppSpacing.space3),
          _InfoCard(
            title: 'City Emergency Services',
            subtitle: assignment.distanceKm == null
                ? 'Assigned and on the way'
                : '${assignment.distanceKm!.toStringAsFixed(2)} km away',
            icon: Icons.local_hospital_rounded,
          ),
          if(state.outcome != null) ...[
            const SizedBox(height: AppSpacing.space3),
            _InfoCard(
              title: 'Dispatch update',
              subtitle: state.outcome!.message,
              icon: Icons.swap_horiz_rounded,
              highlighted: true,
            ),
          ],
          if(state.callerMessage != null) ...[
            const SizedBox(height: AppSpacing.space3),
            _InfoCard(
              title: 'Ambulance update',
              subtitle: state.callerMessage!,
              icon: Icons.swap_horiz_rounded,
              highlighted: true,
            ),
          ],
          const SizedBox(height: AppSpacing.space4),
          const _TripMap(),
          const SizedBox(height: AppSpacing.space3),
          Text(
            'Arrival simulation starts now: ${state.remainingSeconds} seconds remaining.',
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.bodyMedium
                ?.copyWith(color: AppColors.muted),
          ),
          const SizedBox(height: AppSpacing.space3),
          _AboutDriverRow(assignment: assignment),
          if(state.hospitalError != null) ...[
            const SizedBox(height: AppSpacing.space4),
            _ErrorNotice(message: state.hospitalError!),
          ],
          const SizedBox(height: AppSpacing.space4),
          const _DemoNotice(),
        ],
      ),
    );
  }
}

class _EmergencyBusyScreen extends StatelessWidget {
  const _EmergencyBusyScreen();

  @override
  Widget build(BuildContext context) {
    return _FlowFrame(
      emergency: true,
      title: 'No unit available',
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Icon(
              Icons.warning_amber_rounded,
              color: AppColors.orange,
              size: 64,
            ),
            const SizedBox(height: AppSpacing.space4),
            Text(
              'All ambulances are busy',
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.headlineLarge,
            ),
            const SizedBox(height: AppSpacing.space3),
            Text(
              'Your request is in the queue. For a real emergency, call 1122 directly.',
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodyLarge
                  ?.copyWith(color: AppColors.muted),
            ),
            const SizedBox(height: AppSpacing.space5),
            _ActionButton(
              label: 'BACK TO HOME',
              onPressed: () {
                context.read<EmergencyRequestState>().reset();
              },
            ),
          ],
        ),
      ),
    );
  }
}

class _EmergencyEnRouteScreen extends StatelessWidget {
  const _EmergencyEnRouteScreen();

  @override
  Widget build(BuildContext context) {
    final state = context.watch<EmergencyRequestState>();
    final assignment = state.result!.assignedAmbulance!;

    return _FlowFrame(
      emergency: true,
      title: 'Ambulance en route',
      onBack: state.reset,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const _StatusPill(label: 'En route', color: AppColors.blue),
          const SizedBox(height: AppSpacing.space3),
          Text(
            'Ambulance is on its way',
            style: Theme.of(context).textTheme.headlineSmall?.copyWith(
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: AppSpacing.space2),
          Text(
            '${assignment.label}\nCity Emergency Services',
            style: Theme.of(context).textTheme.headlineSmall,
          ),
          if(state.callerMessage != null) ...[
            const SizedBox(height: AppSpacing.space3),
            _InfoCard(
              title: 'Ambulance update',
              subtitle: state.callerMessage!,
              icon: Icons.swap_horiz_rounded,
              highlighted: true,
            ),
          ],
          const SizedBox(height: AppSpacing.space4),
          const _TripMap(),
          const SizedBox(height: AppSpacing.space4),
          Text(
            '${state.remainingSeconds} seconds until arrival',
            textAlign: TextAlign.center,
            style: _sectionTitle(context)?.copyWith(color: AppColors.red),
          ),
          const SizedBox(height: AppSpacing.space3),
          _AboutDriverRow(assignment: assignment),
          if(state.hospitalError != null) ...[
            const SizedBox(height: AppSpacing.space4),
            _ErrorNotice(message: state.hospitalError!),
          ],
          const SizedBox(height: AppSpacing.space4),
          const _DemoNotice(),
        ],
      ),
    );
  }
}

class _EmergencyApproachingScreen extends StatelessWidget {
  const _EmergencyApproachingScreen();

  @override
  Widget build(BuildContext context) {
    final state = context.watch<EmergencyRequestState>();

    return _FlowFrame(
      emergency: true,
      title: 'Ambulance approaching',
      onBack: state.reset,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            padding: const EdgeInsets.all(AppSpacing.space5),
            decoration: BoxDecoration(
              color: AppColors.red,
              borderRadius: BorderRadius.circular(AppRadius.md),
            ),
            child: Column(
              children: [
                Text(
                  'AMBULANCE APPROACHING',
                  style: Theme.of(context).textTheme.labelLarge
                      ?.copyWith(color: AppColors.surface),
                ),
                const SizedBox(height: AppSpacing.space2),
                Text(
                  'ARRIVING NOW',
                  style: _largeTitle(context)?.copyWith(color: AppColors.surface),
                ),
                const SizedBox(height: AppSpacing.space2),
                Text(
                  'Here in ${state.remainingSeconds} seconds. Wait at your entrance.',
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.bodyMedium
                      ?.copyWith(color: AppColors.surface),
                ),
              ],
            ),
          ),
          if(state.callerMessage != null) ...[
            const SizedBox(height: AppSpacing.space3),
            _InfoCard(
              title: 'Ambulance update',
              subtitle: state.callerMessage!,
              icon: Icons.swap_horiz_rounded,
              highlighted: true,
            ),
          ],
          const SizedBox(height: AppSpacing.space4),
          const _TripMap(),
          if(state.remainingSeconds <= 0) ...[
            const SizedBox(height: AppSpacing.space4),
            Text(
              'Ambulance has arrived',
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
          const SizedBox(height: AppSpacing.space3),
          _AboutDriverRow(assignment: state.result?.assignedAmbulance),
          if(state.hospitalError != null) ...[
            const SizedBox(height: AppSpacing.space4),
            _ErrorNotice(message: state.hospitalError!),
          ],
          const SizedBox(height: AppSpacing.space4),
          const _DemoNotice(),
        ],
      ),
    );
  }
}

class _AboutDriverRow extends StatefulWidget {
  const _AboutDriverRow({required this.assignment});

  final AmbulanceAssignment? assignment;

  @override
  State<_AboutDriverRow> createState() => _AboutDriverRowState();
}

class _AboutDriverRowState extends State<_AboutDriverRow> {
  bool expanded = false;
  bool pressed = false;

  String shown(String? value) {
    final trimmed = value?.trim() ?? '';
    if(trimmed.isEmpty) {
      return 'N/A';
    }
    return trimmed;
  }

  @override
  Widget build(BuildContext context) {
    final assignment = widget.assignment;
    return GestureDetector(
      onTapDown: (_) {
        setState(() {
          pressed = true;
          expanded = !expanded;
        });
      },
      onTapUp: (_) {
        setState(() {
          pressed = false;
        });
      },
      onTapCancel: () {
        setState(() {
          pressed = false;
        });
      },
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 120),
        padding: const EdgeInsets.all(AppSpacing.space3),
        decoration: BoxDecoration(
          color: pressed ? AppColors.line : AppColors.surface,
          borderRadius: BorderRadius.circular(AppRadius.md),
          border: Border.all(color: AppColors.line, width: 2),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'About driver',
              style: Theme.of(context).textTheme.labelLarge,
            ),
            if(expanded) ...[
              const SizedBox(height: AppSpacing.space2),
              Text(
                'Ambulance: ${shown(assignment?.label)}',
                style: Theme.of(context).textTheme.bodyLarge,
              ),
              Text(
                'Driver: ${shown(assignment?.driverName)}',
                style: Theme.of(context).textTheme.bodyLarge,
              ),
              Text(
                'Phone: ${shown(assignment?.driverPhone)}',
                style: Theme.of(context).textTheme.bodyLarge,
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _EmergencyArrivedScreen extends StatelessWidget {
  const _EmergencyArrivedScreen();

  @override
  Widget build(BuildContext context) {
    final state = context.watch<EmergencyRequestState>();
    final assignment = state.result!.assignedAmbulance!;

    return _FlowFrame(
      emergency: true,
      title: 'Ambulance arrived',
      onBack: state.isCompleting ? null : state.reset,
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const _TripMap(),
            if(state.callerMessage != null) ...[
              const SizedBox(height: AppSpacing.space3),
              _InfoCard(
              title: 'Ambulance update',
              subtitle: state.callerMessage!,
              icon: Icons.swap_horiz_rounded,
              highlighted: true,
            ),
            ],
            const SizedBox(height: AppSpacing.space3),
            Text(
              state.hospitalName ?? '',
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.headlineSmall,
            ),
            Text(
              state.hospitalAddress ?? '',
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodyLarge,
            ),
            const SizedBox(height: AppSpacing.space3),
            Text(
              state.routeProgress() >= 1 ? 'You have arrived' : 'You are on your way',
              textAlign: TextAlign.center,
              style: _largeTitle(context)?.copyWith(fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: AppSpacing.space2),
            Text(
              assignment.label,
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodyLarge
                  ?.copyWith(color: AppColors.muted),
            ),
            const SizedBox(height: AppSpacing.space3),
            _AboutDriverRow(assignment: assignment),
            const SizedBox(height: AppSpacing.space5),
            if(state.isCompleting)
              const Center(
                child: CircularProgressIndicator(color: AppColors.red),
              )
            else if(state.errorMessage != null)
              Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _ErrorNotice(message: state.errorMessage!),
                  const SizedBox(height: AppSpacing.space3),
                  _ActionButton(
                    label: 'TRY AGAIN',
                    emergency: true,
                    onPressed: state.retryCompletion,
                  ),
                ],
              ),
          ],
        ),
      ),
    );
  }
}

class _EmergencyCompleteScreen extends StatelessWidget {
  const _EmergencyCompleteScreen();

  @override
  Widget build(BuildContext context) {
    final assignment = context
        .watch<EmergencyRequestState>()
        .result!
        .assignedAmbulance!;

    return _FlowFrame(
      emergency: true,
      title: 'Request complete',
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Icon(
              Icons.check_circle_rounded,
              color: AppColors.green,
              size: 64,
            ),
            const SizedBox(height: AppSpacing.space4),
            Text(
              'Request complete',
              textAlign: TextAlign.center,
              style: _largeTitle(context),
            ),
            const SizedBox(height: AppSpacing.space2),
            Text(
              'We hope everything is okay.',
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodyLarge
                  ?.copyWith(color: AppColors.muted),
            ),
            const SizedBox(height: AppSpacing.space5),
            _InfoCard(
              title: assignment.label,
              subtitle: 'City Emergency Services',
              icon: Icons.local_hospital_rounded,
            ),
            const SizedBox(height: AppSpacing.space5),
            _ActionButton(
              label: 'BACK TO HOME',
              onPressed: () {
                context.read<EmergencyRequestState>().reset();
              },
            ),
          ],
        ),
      ),
    );
  }
}

enum _UserTab { home, emergency, services, requests, profile }

class _ProfileScreen extends StatelessWidget {
  const _ProfileScreen();

  @override
  Widget build(BuildContext context) {
    final name = context.watch<EmergencyRequestState>().signedInUserName;
    return _FlowFrame(
      title: 'Profile',
      tab: _UserTab.profile,
      fill: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Align(
            child: CircleAvatar(
              radius: 26,
              backgroundColor: AppColors.blue,
              child: Icon(
                Icons.person,
                color: AppColors.surface,
                size: 24,
              ),
            ),
          ),
          const SizedBox(height: AppSpacing.space2),
          Text(
            name ?? 'Hal Jordan',
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.headlineMedium,
          ),
          const SizedBox(height: AppSpacing.space5),
          const _ProfileMenu(),
          const Spacer(),
          _ActionButton(
            label: 'Sign out',
            onPressed: context.read<EmergencyRequestState>().signOutCaller,
          ),
        ],
      ),
    );
  }
}

class _ProfileMenu extends StatelessWidget {
  const _ProfileMenu();

  @override
  Widget build(BuildContext context) {
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: AppColors.surface,
        border: Border.all(color: AppColors.line),
        borderRadius: BorderRadius.circular(AppRadius.lg),
        boxShadow: const [
          BoxShadow(
            color: Color(0x1417212F),
            blurRadius: 18,
            offset: Offset(0, 8),
          ),
        ],
      ),
      child: const Column(
        children: [
          _ProfileMenuRow(
            icon: Icons.location_on_rounded,
            label: 'Saved addresses',
          ),
          Divider(height: 1, thickness: 1, color: AppColors.line),
          _ProfileMenuRow(
            icon: Icons.language_rounded,
            label: 'Language',
            detail: 'English',
          ),
        ],
      ),
    );
  }
}

class _ProfileMenuRow extends StatelessWidget {
  const _ProfileMenuRow({
    required this.icon,
    required this.label,
    this.detail,
  });

  final IconData icon;
  final String label;
  final String? detail;

  @override
  Widget build(BuildContext context) {
    return _PressScale(
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 56),
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.space3,
            vertical: AppSpacing.space2,
          ),
          child: Row(
            children: [
              Container(
                width: 40,
                height: 40,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: AppColors.blue.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(AppRadius.sm),
                ),
                child: Icon(icon, color: AppColors.blue),
              ),
              const SizedBox(width: AppSpacing.space3),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      label,
                      style: Theme.of(context).textTheme.labelLarge,
                    ),
                    if(detail != null)
                      Text(
                        detail!,
                        style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                          color: AppColors.muted,
                        ),
                      ),
                  ],
                ),
              ),
              Text(
                '›',
                style: Theme.of(context).textTheme.labelLarge?.copyWith(
                  color: AppColors.muted,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ProfileRow extends StatelessWidget {
  const _ProfileRow({required this.label, this.onPressed, this.trailing = '›'});

  final String label;
  final VoidCallback? onPressed;
  final String trailing;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: AppColors.surface,
      borderRadius: BorderRadius.circular(AppRadius.sm),
      child: InkWell(
        onTap: onPressed,
        borderRadius: BorderRadius.circular(AppRadius.sm),
        child: Container(
          constraints: const BoxConstraints(minHeight: 56),
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.space3),
          decoration: BoxDecoration(
            border: Border.all(color: AppColors.line),
            borderRadius: BorderRadius.circular(AppRadius.sm),
          ),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  label,
                  style: Theme.of(context).textTheme.labelLarge,
                ),
              ),
              Text(
                trailing,
                style: Theme.of(context).textTheme.labelLarge
                    ?.copyWith(color: AppColors.muted),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _DemoProviderRow extends StatelessWidget {
  const _DemoProviderRow({
    required this.name,
    required this.trade,
    required this.onPressed,
  });

  final String name;
  final String trade;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final tradeKey = trade.toLowerCase();
    final chipText = tradeKey == 'ac technician' ? 'AC technician' : trade;
    final isYellow = tradeKey == 'electrician' || tradeKey == 'ac technician';
    final Color chipColor;
    if(isYellow) {
      chipColor = AppColors.electricianChip;
    }
    else if(tradeKey == 'plumber') {
      chipColor = AppColors.plumberChip;
    }
    else if(tradeKey == 'carpenter') {
      chipColor = AppColors.carpenterChip;
    }
    else {
      chipColor = AppColors.soft;
    }
    final chipTextColor = chipColor == AppColors.electricianChip ||
            chipColor == AppColors.soft
        ? AppColors.ink
        : Colors.white;

    return Material(
      color: AppColors.surface,
      borderRadius: BorderRadius.circular(AppRadius.sm),
      child: InkWell(
        onTap: onPressed,
        borderRadius: BorderRadius.circular(AppRadius.sm),
        child: Container(
          constraints: const BoxConstraints(minHeight: 56),
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.space3,
            vertical: AppSpacing.space2,
          ),
          decoration: BoxDecoration(
            border: Border.all(color: AppColors.line),
            borderRadius: BorderRadius.circular(AppRadius.sm),
          ),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  name,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.labelLarge,
                ),
              ),
              const SizedBox(width: AppSpacing.space2),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: AppSpacing.space2,
                  vertical: AppSpacing.space1,
                ),
                decoration: BoxDecoration(
                  color: chipColor,
                  borderRadius: BorderRadius.circular(AppRadius.sm),
                ),
                child: Text(
                  chipText,
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(
                    color: chipTextColor,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

String _scheduleLabel(BuildContext context, DateTime? scheduledAt) {
  if(scheduledAt == null) {
    return 'Book now';
  }

  final localizations = MaterialLocalizations.of(context);
  final time = localizations.formatTimeOfDay(
    TimeOfDay.fromDateTime(scheduledAt),
  );
  return '${localizations.formatMediumDate(scheduledAt)}\n$time';
}

class _ServicesScreen extends StatelessWidget {
  const _ServicesScreen();

  @override
  Widget build(BuildContext context) {
    final state = context.watch<EmergencyRequestState>();

    return _FlowFrame(
      plainChrome: true,
      title: 'Services',
      tab: _UserTab.services,
      child: _SoftArrive(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('What do you need fixed?', style: _largeTitle(context)),
            const SizedBox(height: AppSpacing.space2),
            Text(
              'Take your time. Compare the right person for the job.',
              style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                color: AppColors.muted,
                height: 1.45,
              ),
            ),
            const SizedBox(height: AppSpacing.space4),
            _PressScale(
              child: _ChoiceCard(
                quiet: true,
                emphasis: true,
                icon: Icons.plumbing,
                title: 'Plumber',
                subtitle: 'View options',
                color: AppColors.green,
                onTap: () {
                  state.openTrade('Plumber');
                },
              ),
            ),
            const SizedBox(height: AppSpacing.space3),
            _PressScale(
              child: _ChoiceCard(
                quiet: true,
                emphasis: true,
                icon: Icons.electrical_services,
                title: 'Electrician',
                subtitle: 'View options',
                color: AppColors.green,
                onTap: () {
                  state.openTrade('Electrician');
                },
              ),
            ),
            const SizedBox(height: AppSpacing.space3),
            _PressScale(
              child: _ChoiceCard(
                quiet: true,
                emphasis: true,
                icon: Icons.carpenter,
                title: 'Carpenter',
                subtitle: 'View options',
                color: AppColors.green,
                onTap: () {
                  state.openTrade('Carpenter');
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _TradeDetailScreen extends StatelessWidget {
  const _TradeDetailScreen();

  @override
  Widget build(BuildContext context) {
    final state = context.watch<EmergencyRequestState>();
    final providers = state.providersForTrade;
    final plumber = state.domesticTrade == 'Plumber';
    final electrician = state.domesticTrade == 'Electrician';
    final carpenter = state.domesticTrade == 'Carpenter';
    final issues = plumber
        ? ['Pipe leak', 'Tap install', 'Water motor', 'Other']
        : electrician
        ? ['AC repair', 'Motor work', 'Generator work', 'Other']
        : carpenter
        ? ['Cabinet work', 'Door work', 'Kitchen work', 'Floor work', 'Other']
        : ['Other'];

    return _FlowFrame(
      title: state.domesticTrade,
      tab: _UserTab.services,
      onBack: () {
        state.goTo(EmergencyScreen.services);
      },
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            state.domesticTrade,
            style: Theme.of(context).textTheme.headlineLarge,
          ),
          const SizedBox(height: AppSpacing.space4),
          Text('CHOOSE AN ISSUE', style: Theme.of(context).textTheme.labelSmall),
          const SizedBox(height: AppSpacing.space2),
          Wrap(
            spacing: AppSpacing.space2,
            runSpacing: AppSpacing.space2,
            children: issues
                .map(
                  (issue) => _SelectionChip(
                    label: issue,
                    selected: state.domesticIssue == issue,
                    onPressed: () {
                      state.selectDomesticIssue(issue);
                    },
                  ),
                )
                .toList(),
          ),
          const SizedBox(height: AppSpacing.space4),
          OverflowBar(
            alignment: MainAxisAlignment.spaceBetween,
            overflowAlignment: OverflowBarAlignment.start,
            children: [
              Text(
                'CHOOSE A PROVIDER',
                style: Theme.of(context).textTheme.labelSmall,
              ),
              Wrap(
                children: [
                  _ProviderListButton(
                    label: 'Sort',
                    icon: Icons.sort_rounded,
                    active: state.providerSort != null,
                    onPressed: () => _showProviderSort(context, state),
                  ),
                  if(electrician)
                    _ProviderListButton(
                      label: 'Filter',
                      icon: Icons.tune_rounded,
                      active: state.electricianFilters.isNotEmpty,
                      onPressed: () => _showElectricianFilter(context, state),
                    ),
                ],
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.space2),
          if(state.providersLoading)
            const Center(child: CircularProgressIndicator()),
          if(state.providersError != null) ...[
            _ErrorNotice(message: state.providersError!),
            const SizedBox(height: AppSpacing.space3),
            _SecondaryButton(label: 'Try again', onPressed: state.loadProviders),
          ],
          if(!state.providersLoading &&
              state.providersError == null &&
              providers.isEmpty)
            Text(
              'No ${state.domesticTrade.toLowerCase()} is listed right now.',
              style: Theme.of(context).textTheme.bodyLarge
                  ?.copyWith(color: AppColors.muted),
            ),
          for(final provider in providers) ...[
            _ProviderCard(
              key: ValueKey(provider.id),
              provider: provider,
              job: provider.specialisationName ?? state.domesticTrade,
              distanceMetres: state.providerDistanceMetres(provider),
              distanceLoading: state.providerDistanceLoading(provider),
              selected: state.chosenProvider?.id == provider.id,
              onTap: () {
                state.chooseProvider(provider);
              },
            ),
            const SizedBox(height: AppSpacing.space2),
          ],
          const SizedBox(height: AppSpacing.space5),
          _ActionButton(
            label: 'Book ${state.domesticTrade.toLowerCase()}',
            color: AppColors.green,
            onPressed: state.chosenProvider == null
                ? null
                : () {
                    state.goTo(EmergencyScreen.serviceDescription);
                  },
          ),
          if(providers.any((provider) => state.providerDistanceMetres(provider) != null))
            Wrap(
              alignment: WrapAlignment.center,
              children: [
                TextButton(
                  onPressed: () => launchUrl(Uri.https('www.openstreetmap.org', '/copyright')),
                  child: const Text('© OpenStreetMap contributors'),
                ),
                TextButton(
                  onPressed: () => launchUrl(Uri.https('www.openstreetmap.org')),
                  child: const Text('Fix the map'),
                ),
              ],
            ),
        ],
      ),
    );
  }
}

class _ProviderListButton extends StatelessWidget {
  const _ProviderListButton({
    required this.label,
    required this.icon,
    required this.active,
    required this.onPressed,
  });

  final String label;
  final IconData icon;
  final bool active;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final color = active ? AppColors.blue : AppColors.ink;
    return _PressScale(
      child: InkWell(
        onTap: onPressed,
        borderRadius: BorderRadius.circular(8),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48, minWidth: 48),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: AppSpacing.space2),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: 18, color: color),
                const SizedBox(width: AppSpacing.space2),
                Flexible(
                  child: Text(
                    label,
                    semanticsLabel: active ? '$label applied' : null,
                    style: Theme.of(context).textTheme.labelLarge?.copyWith(
                      color: color,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

Future<void> _showProviderSort(
  BuildContext context,
  EmergencyRequestState state,
) async {
  var by = state.providerSort?.by;
  final reduceMotion = MediaQuery.disableAnimationsOf(context);
  final solidSheet = reduceMotion || MediaQuery.highContrastOf(context);
  final choice = await showModalBottomSheet<ProviderSortBy>(
    context: context,
    backgroundColor: Colors.transparent,
    barrierColor: const Color(0x8A17212F),
    isScrollControlled: true,
    sheetAnimationStyle: AnimationStyle(
      duration: reduceMotion ? Duration.zero : const Duration(milliseconds: 320),
      reverseDuration: reduceMotion ? Duration.zero : const Duration(milliseconds: 280),
      curve: Curves.easeOutCubic,
      reverseCurve: Curves.easeInCubic,
    ),
    builder: (sheetContext) => StatefulBuilder(
      builder: (context, setSheetState) {
        final optionStyle = Theme.of(context).textTheme.bodyLarge?.copyWith(
          fontWeight: FontWeight.w600,
          letterSpacing: 0,
        );
        return Padding(
          padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
          child: ClipRRect(
            borderRadius: const BorderRadius.vertical(top: Radius.circular(16)),
            child: BackdropFilter(
              filter: ImageFilter.blur(
                sigmaX: solidSheet ? 0 : 20,
                sigmaY: solidSheet ? 0 : 20,
              ),
              child: Material(
                color: solidSheet ? AppColors.surface : const Color(0xC7FFFFFF),
                child: DecoratedBox(
                decoration: BoxDecoration(
                  border: Border(
                    top: BorderSide(
                      color: solidSheet ? AppColors.ink : const Color(0x66FFFFFF),
                    ),
                  ),
                ),
                child: SafeArea(
                  top: false,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(
                      AppSpacing.space4,
                      AppSpacing.space2,
                      AppSpacing.space4,
                      AppSpacing.space4,
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        const ExcludeSemantics(
                          child: Center(
                            child: _SheetGrabber(),
                          ),
                        ),
                        const SizedBox(height: AppSpacing.space3),
                        RadioGroup<ProviderSortBy>(
                          groupValue: by,
                          onChanged: (value) => setSheetState(() => by = value),
                          child: Column(
                            children: [
                              RadioListTile<ProviderSortBy>(
                                value: ProviderSortBy.rating,
                                title: Text(
                                  'Sort by rating, highest to lowest',
                                  style: optionStyle,
                                ),
                                activeColor: AppColors.blue,
                                controlAffinity: ListTileControlAffinity.leading,
                                contentPadding: EdgeInsets.zero,
                              ),
                              RadioListTile<ProviderSortBy>(
                                value: ProviderSortBy.distance,
                                title: Text(
                                  'Sort by distance, nearest to farthest',
                                  style: optionStyle,
                                ),
                                activeColor: AppColors.blue,
                                controlAffinity: ListTileControlAffinity.leading,
                                contentPadding: EdgeInsets.zero,
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: AppSpacing.space3),
                        Align(
                          alignment: AlignmentDirectional.centerEnd,
                          child: _PressScale(
                            child: FilledButton(
                              style: FilledButton.styleFrom(
                                backgroundColor: AppColors.blue,
                                foregroundColor: AppColors.surface,
                                disabledBackgroundColor: AppColors.line,
                                minimumSize: const Size(48, 48),
                                shape: const StadiumBorder(),
                              ),
                              onPressed: by == null ? null : () {
                                Navigator.pop(sheetContext, by);
                              },
                              child: const Text('Apply'),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                ),
              ),
            ),
          ),
        );
      },
    ),
  );
  if(choice != null && context.mounted) {
    await state.applyProviderSort(choice);
  }
}

class _SheetGrabber extends StatelessWidget {
  const _SheetGrabber();

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 36,
      height: 5,
      decoration: BoxDecoration(
        color: AppColors.ink.withValues(alpha: 0.22),
        borderRadius: BorderRadius.circular(3),
      ),
    );
  }
}

Future<void> _showElectricianFilter(
  BuildContext context,
  EmergencyRequestState state,
) {
  final ticked = {...state.electricianFilters};
  return showDialog<void>(
    context: context,
    builder: (dialogContext) {
      return StatefulBuilder(
        builder: (context, setDialogState) {
          Widget row(String label, String trade) {
            return InkWell(
              onTap: () {
                setDialogState(() {
                  if(!ticked.add(trade)) {
                    ticked.remove(trade);
                  }
                });
              },
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 52),
                child: Row(
                  children: [
                    IgnorePointer(
                      child: Checkbox(
                        value: ticked.contains(trade),
                        onChanged: (_) {},
                        activeColor: AppColors.blue,
                      ),
                    ),
                    const SizedBox(width: AppSpacing.space2),
                    Text(
                      label,
                      style: Theme.of(context).textTheme.labelLarge?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
            );
          }

          return Dialog(
            backgroundColor: AppColors.surface,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
            ),
            child: Padding(
              padding: const EdgeInsets.all(AppSpacing.space4),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  row('Electrician', 'electrician'),
                  row('AC technician', 'ac technician'),
                  const SizedBox(height: AppSpacing.space3),
                  Align(
                    alignment: Alignment.centerRight,
                    child: _ActionButton(
                      label: 'Done',
                      onPressed: () {
                        state.setElectricianFilters(ticked);
                        Navigator.pop(dialogContext);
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

class _ServiceDescriptionScreen extends StatelessWidget {
  const _ServiceDescriptionScreen();

  @override
  Widget build(BuildContext context) {
    final state = context.watch<EmergencyRequestState>();
    final plumber = state.domesticTrade == 'Plumber';

    return _FlowFrame(
      title: 'Service details',
      tab: _UserTab.services,
      onBack: () {
        state.goTo(EmergencyScreen.tradeDetail);
      },
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Describe the problem',
            style: Theme.of(context).textTheme.headlineLarge,
          ),
          const SizedBox(height: AppSpacing.space4),
          if(plumber) ...[
            Text(
              'SELECT SPECIFIC ISSUE',
              style: Theme.of(context).textTheme.labelSmall,
            ),
            const SizedBox(height: AppSpacing.space2),
            Wrap(
              spacing: AppSpacing.space2,
              runSpacing: AppSpacing.space2,
              children: ['Water leak', 'Low pressure', 'Blocked pipe']
                  .map(
                    (issue) => _SelectionChip(
                      label: issue,
                      selected: state.domesticSpecificIssue == issue,
                      onPressed: () {
                        state.selectSpecificIssue(issue);
                      },
                    ),
                  )
                  .toList(),
            ),
            const SizedBox(height: AppSpacing.space4),
          ],
          TextFormField(
            initialValue: state.domesticDescription,
            minLines: 3,
            maxLines: 4,
            onChanged: state.setDomesticDescription,
            decoration: InputDecoration(
              labelText: 'Describe your service problem',
              hintText: plumber ? 'Kitchen sink leaking from pipe joint.' : null,
              border: const OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: AppSpacing.space3),
          JobPhotoEditor(state: state, addButton: (action) =>
            _SecondaryButton(label: 'Add photo', onPressed: action)),
          const SizedBox(height: AppSpacing.space5),
          _ActionButton(
            label: 'Continue',
            onPressed: () {
              state.goTo(EmergencyScreen.serviceLocation);
            },
          ),
        ],
      ),
    );
  }
}

class _ServiceLocationScreen extends StatefulWidget {
  const _ServiceLocationScreen();

  @override
  State<_ServiceLocationScreen> createState() => _ServiceLocationScreenState();
}

class _ServiceLocationScreenState extends State<_ServiceLocationScreen> {
  static const _openCenter = LatLng(24.8600, 67.0100);
  final _mapController = MapController();
  final _addressController = TextEditingController();
  var _busy = false;
  String? _message;

  @override
  void dispose() {
    _mapController.dispose();
    _addressController.dispose();
    super.dispose();
  }

  void _useHomeLocation() {
    final state = context.read<EmergencyRequestState>();
    final latitude = state.homeLatitude;
    final longitude = state.homeLongitude;
    final address = state.homeAddress;
    if(latitude == null || longitude == null || address == null) {
      setState(() {
        _message = 'Set a location from the home address first.';
      });
      return;
    }
    _dropPin(state, latitude: latitude, longitude: longitude, address: address);
  }

  Future<void> _useDeviceLocation() async {
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      final serviceEnabled = await Geolocator.isLocationServiceEnabled();
      if(!serviceEnabled) {
        setState(() {
          _message = 'Location is turned off. Type the address instead.';
        });
        return;
      }

      var permission = await Geolocator.checkPermission();
      if(permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
      }
      if(permission == LocationPermission.denied ||
          permission == LocationPermission.deniedForever) {
        setState(() {
          _message = 'Location permission is off. Type the address instead.';
        });
        return;
      }

      final position = await Geolocator.getCurrentPosition();
      if(!mounted) {
        return;
      }
      final state = context.read<EmergencyRequestState>();
      final address = await state.labelForCoordinates(
        position.latitude,
        position.longitude,
      );
      if(!mounted) {
        return;
      }
      _dropPin(
        state,
        latitude: position.latitude,
        longitude: position.longitude,
        address: address,
      );
    } catch (_) {
      if(!mounted) {
        return;
      }
      setState(() {
        _message = 'Your location could not be read. Type the address instead.';
      });
    } finally {
      if(mounted) {
        setState(() {
          _busy = false;
        });
      }
    }
  }

  Future<void> _lookupAddress() async {
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      final state = context.read<EmergencyRequestState>();
      final place = await state.lookupAddress(_addressController.text);
      if(!mounted) {
        return;
      }
      if(place == null) {
        setState(() {
          _message = 'That address was not found.';
        });
        return;
      }
      _dropPin(
        state,
        latitude: place.latitude,
        longitude: place.longitude,
        address: place.address,
      );
    } catch (_) {
      if(!mounted) {
        return;
      }
      setState(() {
        _message = 'The address lookup did not finish. Try again.';
      });
    } finally {
      if(mounted) {
        setState(() {
          _busy = false;
        });
      }
    }
  }

  void _dropPin(
    EmergencyRequestState state, {
    required double latitude,
    required double longitude,
    required String address,
  }) {
    state.setDomesticPin(
      latitude: latitude,
      longitude: longitude,
      address: address,
    );
    _mapController.move(LatLng(latitude, longitude), 16);
    setState(() {
      _message = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<EmergencyRequestState>();
    final pin = state.domesticPinLatitude == null ||
            state.domesticPinLongitude == null
        ? null
        : LatLng(state.domesticPinLatitude!, state.domesticPinLongitude!);

    return _FlowFrame(
      title: 'Location',
      tab: _UserTab.services,
      onBack: () {
        state.goTo(EmergencyScreen.serviceDescription);
      },
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Where should we send the provider?',
            style: Theme.of(context).textTheme.headlineLarge,
          ),
          const SizedBox(height: AppSpacing.space4),
          SizedBox(
            height: 220,
            child: FlutterMap(
              mapController: _mapController,
              options: MapOptions(
                initialCenter: pin ?? _openCenter,
                initialZoom: pin == null ? 12 : 16,
              ),
              children: [
                TileLayer(
                  urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
                  userAgentPackageName: 'com.madadplus.madad_plus_mobile',
                  tileProvider: Platform.environment['FLUTTER_TEST'] == 'true'
                      ? _TestTileProvider()
                      : NetworkTileProvider(),
                ),
                if(pin != null)
                  MarkerLayer(
                    markers: [
                      Marker(
                        point: pin,
                        width: 40,
                        height: 40,
                        child: const Icon(
                          Icons.location_on,
                          color: AppColors.red,
                          size: 40,
                        ),
                      ),
                    ],
                  ),
              ],
            ),
          ),
          const SizedBox(height: AppSpacing.space4),
          _ActionButton(
            label: 'Find my location',
            onPressed: _busy ? null : _useDeviceLocation,
          ),
          const SizedBox(height: AppSpacing.space3),
          _SecondaryButton(
            label: 'Use my current location',
            onPressed: _busy ? null : _useHomeLocation,
          ),
          const SizedBox(height: AppSpacing.space4),
          TextField(
            controller: _addressController,
            decoration: const InputDecoration(
              labelText: 'Address',
              border: OutlineInputBorder(),
            ),
            textInputAction: TextInputAction.search,
            onSubmitted: (_) {
              if(!_busy) {
                _lookupAddress();
              }
            },
          ),
          const SizedBox(height: AppSpacing.space3),
          _ActionButton(
            label: 'Show on map',
            onPressed: _busy ? null : _lookupAddress,
          ),
          if(_message != null) ...[
            const SizedBox(height: AppSpacing.space4),
            _ErrorNotice(message: _message!),
          ],
          const SizedBox(height: AppSpacing.space5),
          _ActionButton(
            label: 'Continue',
            onPressed: pin == null
                ? null
                : () {
                    state.goTo(EmergencyScreen.serviceSchedule);
                  },
          ),
        ],
      ),
    );
  }
}

class _ServiceScheduleScreen extends StatelessWidget {
  const _ServiceScheduleScreen();

  Future<void> pickLater(
    BuildContext context,
    EmergencyRequestState state,
  ) async {
    final now = DateTime.now();
    final date = await showDatePicker(
      context: context,
      initialDate: now,
      firstDate: now,
      lastDate: now.add(const Duration(days: 30)),
    );
    if(date == null || !context.mounted) {
      return;
    }

    final start = await showModalBottomSheet<DateTime>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      builder: (_) => _BookingWindowSheet(date: date, state: state),
    );
    if(start == null || !context.mounted) {
      return;
    }
    state.scheduleDomestic(start);
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<EmergencyRequestState>();
    final later = state.domesticScheduledAt != null;

    return _FlowFrame(
      title: 'Schedule',
      tab: _UserTab.services,
      onBack: () {
        state.goTo(EmergencyScreen.serviceLocation);
      },
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'When do you need help?',
            style: Theme.of(context).textTheme.headlineLarge,
          ),
          const SizedBox(height: AppSpacing.space4),
          _ChoiceCard(
            icon: Icons.bolt,
            title: 'Book now',
            subtitle: 'Within about one hour',
            color: later ? AppColors.muted : AppColors.green,
            onTap: () {
              state.scheduleDomestic(null);
            },
          ),
          const SizedBox(height: AppSpacing.space3),
          _ChoiceCard(
            icon: Icons.schedule,
            title: 'Book for later',
            subtitle: later
                ? _scheduleLabel(context, state.domesticScheduledAt)
                : 'Choose date and time',
            color: later ? AppColors.green : AppColors.muted,
            onTap: () {
              pickLater(context, state);
            },
          ),
          const SizedBox(height: AppSpacing.space5),
          _ActionButton(
            label: 'Continue',
            onPressed: () {
              state.goTo(EmergencyScreen.serviceConfirm);
            },
          ),
        ],
      ),
    );
  }
}

class _BookingWindowSheet extends StatefulWidget {
  const _BookingWindowSheet({required this.date, required this.state});

  final DateTime date;
  final EmergencyRequestState state;

  @override
  State<_BookingWindowSheet> createState() => _BookingWindowSheetState();
}

class _BookingWindowSheetState extends State<_BookingWindowSheet> {
  DateTime? _start;
  Future<bool>? _availability;

  void _check(DateTime start) {
    setState(() {
      _start = start;
      _availability = start.isBefore(DateTime.now())
          ? null : widget.state.domesticWindowAvailable(start);
    });
  }

  Future<void> _pickStart() async {
    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(_start ?? DateTime.now()),
    );
    if(time == null || !mounted) return;
    final date = widget.date;
    _check(DateTime(date.year, date.month, date.day, time.hour, time.minute));
  }

  @override
  Widget build(BuildContext context) {
    final start = _start;
    final end = start?.add(const Duration(hours: 2));
    final locale = MaterialLocalizations.of(context);
    String time(DateTime instant) => locale.formatTimeOfDay(TimeOfDay.fromDateTime(instant));
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.space5),
        child: FutureBuilder<bool>(
          key: ValueKey(_availability),
          future: _availability,
          builder: (context, snapshot) {
            final available = snapshot.connectionState == ConnectionState.done &&
                snapshot.data == true;
            final message = switch ((start, snapshot.connectionState)) {
              (null, _) => 'Choose a start time.',
              (_, ConnectionState.none) => 'Choose a time in the future.',
              (_, ConnectionState.waiting) => 'Checking availability…',
              _ when snapshot.hasError => 'Availability could not be checked.',
              _ when available => 'This time is available.',
              _ => 'This time overlaps another job. Choose a different time.',
            };
            return SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _SecondaryButton(
                    label: start == null ? 'From: Choose time' : 'From: ${time(start)}',
                    onPressed: _pickStart,
                  ),
                  const SizedBox(height: AppSpacing.space3),
                  Text(end == null ? 'To: —' : 'To: ${time(end)}'
                      '${end.day == widget.date.day ? '' : ' (${locale.formatMediumDate(end)})'}'),
                  const SizedBox(height: AppSpacing.space3),
                  Semantics(liveRegion: true, child: Text(message)),
                  if(snapshot.hasError && start != null)
                    TextButton(onPressed: () => _check(start), child: const Text('Try again')),
                  const SizedBox(height: AppSpacing.space4),
                  _ActionButton(
                    label: 'Confirm',
                    onPressed: available && start != null ? () {
                      if(start.isAfter(DateTime.now())) {
                        Navigator.of(context).pop(start);
                      }
                      else {
                        _check(start);
                      }
                    } : null,
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}

class _ServiceConfirmScreen extends StatelessWidget {
  const _ServiceConfirmScreen();

  @override
  Widget build(BuildContext context) {
    final state = context.watch<EmergencyRequestState>();

    return _FlowFrame(
      title: 'Confirm service',
      tab: _UserTab.services,
      onBack: () {
        state.goTo(EmergencyScreen.serviceSchedule);
      },
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Confirm your request',
            style: Theme.of(context).textTheme.headlineLarge,
          ),
          const SizedBox(height: AppSpacing.space4),
          _InfoCard(
            title: state.domesticTrade,
            subtitle:
                '${state.domesticIssue}\n${state.domesticAddress.trim()}\n${_scheduleLabel(context, state.domesticScheduledAt)}${state.domesticDescription.trim().isEmpty ? '' : '\n${state.domesticDescription.trim()}'}',
            icon: Icons.handyman_rounded,
          ),
          if(state.chosenProvider != null) ...[
            const SizedBox(height: AppSpacing.space3),
            _InfoCard(
              title: state.chosenProvider!.name,
              subtitle: '',
              subtitleChild: _StarRating(
                rating: state.chosenProvider!.rating,
                style: Theme.of(context).textTheme.bodyMedium
                    ?.copyWith(color: AppColors.muted),
              ),
              icon: Icons.person_rounded,
            ),
          ],
          if(state.draftPhotos.isNotEmpty)
            JobPhotoList.draft(state.draftPhotos),
          const SizedBox(height: AppSpacing.space4),
          Text(
            'Inspection fee: ${state.inspectionFeeText}. Repair cost is set after the visit.',
            style: Theme.of(context).textTheme.bodyLarge?.copyWith(
              fontWeight: FontWeight.w700,
            ),
          ),
          if(state.domesticNotice != null) ...[
            const SizedBox(height: AppSpacing.space3),
            _ErrorNotice(message: state.domesticNotice!),
          ],
          const SizedBox(height: AppSpacing.space5),
          Row(
            children: [
              Expanded(
                child: _SecondaryButton(
                  label: 'Cancel',
                  onPressed: state.domesticSending && state.photoSubmission != null
                      ? null : state.cancelDomestic,
                ),
              ),
              const SizedBox(width: AppSpacing.space3),
              Expanded(
                child: _ActionButton(
                  label: 'Confirm',
                  onPressed: state.domesticSending ? null : () => state.confirmDomestic(
                    retryPhoto: (number) async {
                      if (!context.mounted) return null;
                      return showDialog<bool>(context: context, builder: (ctx) => AlertDialog(
                        title: const Text('Photo upload failed'),
                        content: Text('Photo $number couldn’t upload.'),
                        actions: [
                          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Continue without this photo')),
                          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Retry')),
                        ],
                      ));
                    },
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _DomesticJobScreen extends StatefulWidget {
  const _DomesticJobScreen();

  @override
  State<_DomesticJobScreen> createState() => _DomesticJobScreenState();
}

class _DomesticJobScreenState extends State<_DomesticJobScreen> {
  bool showingProfile = false;
  int stars = 0;

  String providerName(EmergencyRequestState state) {
    return state.domesticBooking?.providerName ??
        state.chosenProvider?.name ??
        state.providerProfile?.name ??
        'Your provider';
  }

  String providerTrade(EmergencyRequestState state) {
    return state.domesticBooking?.specialisationName ??
        state.chosenProvider?.specialisationName ??
        state.domesticTrade;
  }

  double? providerRating(EmergencyRequestState state) {
    return state.domesticBooking?.providerRating ?? state.chosenProvider?.rating;
  }

  String? providerPhone(EmergencyRequestState state) {
    final phone = state.domesticBooking?.providerPhone ??
        state.chosenProvider?.phone;
    if(phone == null || phone.trim().isEmpty) {
      return null;
    }
    return phone.trim();
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<EmergencyRequestState>();

    if(showingProfile) {
      return providerProfile(context, state);
    }

    final booking = state.domesticBooking;
    if(booking != null && booking.waitingToStart && booking.finishedAt == null) {
      return _FlowFrame(
        title: booking.scheduledAt == null ? 'Request accepted' : 'Scheduled request',
        tab: _UserTab.services,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if(booking.scheduledAt case final scheduledAt?)
              Text(_scheduleLabel(context, scheduledAt.toLocal())),
            const Text('Your provider will let you know when they start the job.'),
          ],
        ),
      );
    }

    return switch(state.domesticJob) {
      DomesticJob.idle || DomesticJob.searching => searching(context, state),
      DomesticJob.assigned => assigned(context, state),
      DomesticJob.enRoute => enRoute(context, state),
      DomesticJob.inProgress ||
      DomesticJob.costReview => inProgress(context, state),
      DomesticJob.refused => refused(context, state),
      DomesticJob.presence => _PresenceCodeScreen(
        key: ValueKey(state.domesticBooking?.requestId),
      ),
      DomesticJob.complete => rating(context, state),
    };
  }

  Widget notice(BuildContext context, EmergencyRequestState state) {
    if(state.domesticNotice == null) {
      return const SizedBox.shrink();
    }

    return Padding(
      padding: const EdgeInsets.only(top: AppSpacing.space3),
      child: Text(
        state.domesticNotice!,
        style: Theme.of(context).textTheme.bodyLarge,
      ),
    );
  }

  Widget callAndChat(EmergencyRequestState state) {
    return Row(
      children: [
        Expanded(
          child: _SecondaryButton(
            label: 'Call',
            onPressed: () async {
              final phone = providerPhone(state);
              if(phone == null) {
                state.showDomesticNotice('This provider has no phone number saved.');
                return;
              }
              final opened = await launchUrl(Uri(scheme: 'tel', path: phone));
              if(!opened) {
                state.showDomesticNotice('The phone app could not be opened.');
              }
            },
          ),
        ),
        const SizedBox(width: AppSpacing.space3),
        Expanded(
          child: _SecondaryButton(
            label: 'Chat',
            onPressed: () {
              state.showDomesticNotice('No message was sent.');
            },
          ),
        ),
      ],
    );
  }

  Widget searching(BuildContext context, EmergencyRequestState state) {
    return _FlowFrame(
      title: 'Finding a provider',
      tab: _UserTab.services,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SizedBox(height: AppSpacing.space6),
          const Center(
            child: SizedBox(
              width: 52,
              height: 52,
              child: CircularProgressIndicator(
                color: AppColors.green,
                strokeWidth: 6,
              ),
            ),
          ),
          const SizedBox(height: AppSpacing.space5),
          Text(
            'Finding a ${state.domesticTrade.toLowerCase()}',
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.headlineLarge,
          ),
          const SizedBox(height: AppSpacing.space3),
          Text(
            'Matching you with an available provider nearby.',
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.bodyLarge
                ?.copyWith(color: AppColors.muted),
          ),
          const SizedBox(height: AppSpacing.space2),
          Text(
            'The provider accepts this from the provider sign-in.',
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.bodyLarge
                ?.copyWith(color: AppColors.muted),
          ),
          const SizedBox(height: AppSpacing.space6),
          _SecondaryButton(
            label: 'Cancel request',
            onPressed: state.cancelDomestic,
          ),
        ],
      ),
    );
  }

  Widget assigned(BuildContext context, EmergencyRequestState state) {
    return _FlowFrame(
      title: 'Provider assigned',
      tab: _UserTab.services,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const _StatusPill(label: 'Provider found', color: AppColors.green),
          const SizedBox(height: AppSpacing.space3),
          _InfoCard(
            title: providerName(state),
            subtitle: providerTrade(state),
            icon: Icons.person_rounded,
          ),
          const SizedBox(height: AppSpacing.space2),
          _StarRating(
            rating: providerRating(state),
            style: Theme.of(context).textTheme.bodyLarge,
          ),
          const SizedBox(height: AppSpacing.space2),
          Text(
            'Inspection fee: ${state.inspectionFeeText}',
            style: Theme.of(context).textTheme.labelLarge,
          ),
          notice(context, state),
          const SizedBox(height: AppSpacing.space5),
          const _BikeTripMap(height: 280),
          const SizedBox(height: AppSpacing.space3),
          callAndChat(state),
          const SizedBox(height: AppSpacing.space3),
          _SecondaryButton(
            label: 'View profile',
            onPressed: () {
              setState(() {
                showingProfile = true;
              });
            },
          ),
          const SizedBox(height: AppSpacing.space3),
          _SecondaryButton(
            label: 'Cancel',
            onPressed: state.cancelAssignedProvider,
          ),
        ],
      ),
    );
  }

  Widget providerProfile(BuildContext context, EmergencyRequestState state) {
    return _FlowFrame(
      title: 'Provider profile',
      tab: _UserTab.services,
      onBack: () {
        setState(() {
          showingProfile = false;
        });
      },
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Align(
            child: CircleAvatar(
              radius: 26,
              backgroundColor: AppColors.green,
              child: Icon(
                Icons.person,
                color: AppColors.surface,
                size: 24,
              ),
            ),
          ),
          const SizedBox(height: AppSpacing.space2),
          Text(
            providerName(state),
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.headlineMedium,
          ),
          Text(
            providerTrade(state),
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.bodyLarge
                ?.copyWith(color: AppColors.muted),
          ),
          Center(
            child: _StarRating(
              rating: providerRating(state),
              style: Theme.of(context).textTheme.bodyLarge,
            ),
          ),
        ],
      ),
    );
  }

  Widget enRoute(BuildContext context, EmergencyRequestState _) {
    return _FlowFrame(
      title: 'Provider assigned',
      tab: _UserTab.services,
      fill: true,
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          const SizedBox(
            width: 64,
            height: 64,
            child: CircularProgressIndicator(
              color: AppColors.green,
              strokeWidth: 6,
            ),
          ),
          const SizedBox(height: AppSpacing.space4),
          Text(
            'Wait for the provider to finish inspecting.',
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.bodyLarge,
          ),
        ],
      ),
    );
  }

  Widget inProgress(BuildContext context, EmergencyRequestState _) {
    return _FlowFrame(
      title: 'Service in progress',
      tab: _UserTab.services,
      fill: true,
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          const SizedBox(
            width: 48,
            height: 48,
            child: CircularProgressIndicator(
              color: AppColors.blue,
              strokeWidth: 5,
            ),
          ),
          const SizedBox(height: AppSpacing.space4),
          Text(
            'Job underway.',
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.headlineLarge,
          ),
        ],
      ),
    );
  }

  Widget refused(BuildContext context, EmergencyRequestState state) {
    return _FlowFrame(
      title: 'Confirm final cost',
      tab: _UserTab.services,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Inspection fee only',
            style: Theme.of(context).textTheme.headlineLarge,
          ),
          const SizedBox(height: AppSpacing.space3),
          Text(
            state.amountOwed!,
            style: Theme.of(context).textTheme.headlineSmall,
          ),
          const SizedBox(height: AppSpacing.space5),
          _ActionButton(
            label: 'Back to services',
            onPressed: () {
              state.finishDomestic(EmergencyScreen.services);
            },
          ),
        ],
      ),
    );
  }

  Widget rating(BuildContext context, EmergencyRequestState state) {
    return _FlowFrame(
      title: 'Service complete',
      tab: _UserTab.services,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SizedBox(height: AppSpacing.space5),
          const Icon(
            Icons.check_circle_rounded,
            color: AppColors.green,
            size: 52,
          ),
          const SizedBox(height: AppSpacing.space3),
          Text(
            'How was ${providerName(state)}?',
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.headlineLarge,
          ),
          const SizedBox(height: AppSpacing.space2),
          Text(
            'Your rating helps other customers choose.',
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.bodyLarge
                ?.copyWith(color: AppColors.muted),
          ),
          const SizedBox(height: AppSpacing.space3),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              for(var star = 1; star <= 5; star++)
                IconButton(
                  tooltip: 'Rate $star stars',
                  icon: Icon(
                    star <= stars ? Icons.star_rounded : Icons.star_border_rounded,
                    color: AppColors.orange,
                    size: 36,
                  ),
                  onPressed: () {
                    setState(() {
                      stars = star;
                    });
                  },
                ),
            ],
          ),
          const SizedBox(height: AppSpacing.space3),
          const TextField(
            minLines: 3,
            maxLines: 4,
            decoration: InputDecoration(
              labelText: 'Optional service review',
              hintText: 'Add a review (optional)',
              border: OutlineInputBorder(),
            ),
          ),
          if(state.domesticNotice != null) ...[
            const SizedBox(height: AppSpacing.space3),
            Text(
              state.domesticNotice!,
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodyLarge,
            ),
          ],
          const SizedBox(height: AppSpacing.space5),
          _ActionButton(
            label: 'Submit rating',
            onPressed: () async {
              final saved = await state.submitProviderRating(stars);
              if(!saved || !context.mounted) {
                return;
              }
              state.finishDomestic(EmergencyScreen.home);
            },
          ),
          const SizedBox(height: AppSpacing.space3),
          _SecondaryButton(
            label: 'Skip',
            onPressed: () {
              state.finishDomestic(EmergencyScreen.home);
            },
          ),
        ],
      ),
    );
  }
}

class _CostReviewScreen extends StatefulWidget {
  const _CostReviewScreen();

  @override
  State<_CostReviewScreen> createState() => _CostReviewScreenState();
}

class _CostReviewScreenState extends State<_CostReviewScreen> {
  final rows = [
    (component: TextEditingController(), price: TextEditingController()),
  ];

  @override
  void dispose() {
    for(final row in rows) {
      row.component.dispose();
      row.price.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<EmergencyRequestState>();
    final provider = state.costFromProvider;
    final booking = state.domesticBooking;
    final source = provider ? state.activeJob : booking;
    final showField = provider && source?.quotedTotal == null;
    final completeRows = <({String name, double price})>[];
    var partsTotal = 0;
    for(final row in rows) {
      final name = row.component.text.trim();
      final price = int.tryParse(row.price.text);
      if(name.isNotEmpty && price != null) {
        completeRows.add((name: name, price: price.toDouble()));
        partsTotal += price;
      }
    }
    final receiptFee = booking?.receiptInspectionFee;
    double? decidedFee;
    if(provider) {
      for(final job in state.providerJobs) {
        if(job.finalTotal != null && job.receiptInspectionFee != null) {
          decidedFee = job.receiptInspectionFee;
        }
      }
    }
    final feeNumber = receiptFee ?? decidedFee;
    final feeValue = showField
        ? state.providerProfile?.inspectionFee ?? state.currentInspectionFee
        : feeNumber ?? state.currentInspectionFee;
    final feeText = feeValue == null
        ? 'x'
        : 'Rs. ${feeValue.toStringAsFixed(0)}';
    final serviceCharges = source?.quotedTotal ?? 0;
    final inspectionCharges =
        source?.receiptInspectionFee ?? source?.inspectionFee ?? feeValue ?? 0;
    final issue = provider
        ? _typeAndNote(source?.description ?? '').$1
        : state.domesticIssue;

    return _FlowFrame(
      title: 'Confirm final cost',
      tab: state.costFromProvider ? null : _UserTab.services,
      rightPadding: showField ? 0 : AppSpacing.space4,
      onBack: state.backFromCostReview,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if(showField) ...[
            Text(
              'Payment Receipt',
              style: Theme.of(context).textTheme.headlineLarge,
            ),
            const SizedBox(height: AppSpacing.space4),
            Text(
              'Inspection fee: $feeText',
              style: Theme.of(context).textTheme.labelLarge,
            ),
            for(final row in rows) ...[
              const SizedBox(height: AppSpacing.space3),
              LayoutBuilder(
                key: ObjectKey(row.component),
                builder: (context, constraints) => Row(
                children: [
                  SizedBox(
                    width: (constraints.maxWidth - AppSpacing.space4 - AppSpacing.space3) * 2 / 3,
                    child: TextField(
                      controller: row.component,
                      onChanged: (_) {
                        setState(() {});
                      },
                      decoration: const InputDecoration(
                        labelText: 'Component',
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ),
                  const SizedBox(width: AppSpacing.space3),
                  Expanded(
                    child: TextField(
                      controller: row.price,
                      keyboardType: TextInputType.number,
                      inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                      onChanged: (_) {
                        setState(() {});
                      },
                      decoration: const InputDecoration(
                        labelText: 'Price',
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ),
                  if(row != rows.first)
                    IconButton(
                      tooltip: 'Remove row',
                      icon: const Icon(Icons.remove_circle_outline),
                      onPressed: () {
                        setState(() {
                          rows.remove(row);
                        });
                        WidgetsBinding.instance.addPostFrameCallback((_) {
                          row.component.dispose();
                          row.price.dispose();
                        });
                      },
                    )
                  else
                    const SizedBox(width: 48),
                ],
                ),
              ),
            ],
            const SizedBox(height: AppSpacing.space2),
            Align(
              child: _SecondaryButton(
                label: 'Add tab',
                onPressed: () {
                  setState(() {
                    rows.add((
                      component: TextEditingController(),
                      price: TextEditingController(),
                    ));
                  });
                },
              ),
            ),
            const SizedBox(height: AppSpacing.space3),
            Padding(
              padding: const EdgeInsets.only(right: AppSpacing.space4),
              child: Text(
                'Parts total: Rs. $partsTotal',
                textAlign: TextAlign.end,
                style: Theme.of(context).textTheme.labelLarge,
              ),
            ),
            if(feeValue != null) ...[
              const SizedBox(height: AppSpacing.space2),
              Padding(
                padding: const EdgeInsets.only(right: AppSpacing.space4),
                child: Text(
                  'Final total: Rs. ${(partsTotal + feeValue).toStringAsFixed(0)}',
                  textAlign: TextAlign.end,
                  style: Theme.of(context).textTheme.labelLarge,
                ),
              ),
            ],
          ],
          if(!showField)
            _PaymentReceipt(
              issue: issue,
              providerName: source?.providerName ?? '',
              customerName: source?.userName ?? '',
              lines: source?.components ?? const [],
              serviceCharges: serviceCharges,
              inspectionCharges: inspectionCharges,
            ),
          if(state.domesticNotice != null) ...[
            const SizedBox(height: AppSpacing.space3),
            Text(
              state.domesticNotice!,
              style: Theme.of(context).textTheme.bodyLarge,
            ),
          ],
          const SizedBox(height: AppSpacing.space5),
          if(!showField && provider)
            Text(
              'Waiting for the customer.',
              style: Theme.of(context).textTheme.bodyLarge
                  ?.copyWith(color: AppColors.muted),
            ),
          if(showField) ...[
            Transform.translate(
              offset: const Offset(-AppSpacing.space4 / 2, 0),
              child: _ActionButton(
              label: 'Submit',
              color: AppColors.green,
              onPressed: state.costWaiting || completeRows.isEmpty
                  ? null
                  : () {
                      state.submitRepairTotal(
                        '$partsTotal',
                        components: completeRows,
                      );
                    },
              ),
            ),
            const SizedBox(height: AppSpacing.space3),
          ],
          if(!showField && !provider) ...[
            _PressScale(
              child: _ActionButton(
                label: 'Accept',
                color: AppColors.green,
                onPressed: () {
                  state.decideRepairTotal(accept: true);
                },
              ),
            ),
            const SizedBox(height: AppSpacing.space3),
            _PressScale(
              child: _SecondaryButton(
                label: 'Refuse',
                onPressed: () {
                  state.decideRepairTotal(accept: false);
                },
              ),
            ),
          ],
          if(showField)
            Transform.translate(
              offset: const Offset(-AppSpacing.space4 / 2, 0),
              child: _SecondaryButton(
                label: 'Report an issue',
                onPressed: () {
                  state.showDomesticNotice('The issue was saved on this phone.');
                },
              ),
            ),
        ],
      ),
    );
  }
}

class _PaymentReceipt extends StatelessWidget {
  const _PaymentReceipt({
    required this.issue,
    required this.providerName,
    required this.customerName,
    required this.lines,
    required this.serviceCharges,
    required this.inspectionCharges,
  });

  final String issue;
  final String providerName;
  final String customerName;
  final List<({String name, double price})> lines;
  final double serviceCharges;
  final double inspectionCharges;

  String rupees(num amount) {
    return 'Rs. ${amount.toStringAsFixed(0)}';
  }

  Widget party(BuildContext context, String label, String name) {
    final base = Theme.of(context).textTheme.bodyLarge;
    return Text.rich(
      TextSpan(
        children: [
          TextSpan(
            text: '$label: ',
            style: base?.copyWith(fontWeight: FontWeight.w700),
          ),
          TextSpan(
            text: name,
            style: base?.copyWith(fontWeight: FontWeight.w400),
          ),
        ],
      ),
    );
  }

  Widget moneyRow(
    BuildContext context,
    String label,
    String amount, {
    bool strong = false,
    bool muted = false,
  }) {
    final style = Theme.of(context).textTheme.bodyLarge?.copyWith(
      fontWeight: strong ? FontWeight.w700 : FontWeight.w400,
      color: muted ? AppColors.muted : AppColors.ink,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    return DecoratedBox(
      decoration: const BoxDecoration(
        border: Border(bottom: BorderSide(color: AppColors.line)),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: AppSpacing.space2),
        child: Row(
          children: [
            Expanded(child: Text(label, style: style)),
            Text(amount, style: style),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final total = serviceCharges + inspectionCharges;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(AppRadius.lg),
        boxShadow: const [
          BoxShadow(
            color: Color(0x1417365D),
            blurRadius: 16,
            offset: Offset(0, 4),
          ),
        ],
      ),
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.space4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(issue, style: _largeTitle(context)),
            const SizedBox(height: AppSpacing.space3),
            party(context, 'Performed by', providerName),
            const SizedBox(height: AppSpacing.space1),
            party(context, 'To', customerName),
            const SizedBox(height: AppSpacing.space4),
            moneyRow(context, 'Component', 'Price', muted: true),
            for(final line in lines)
              moneyRow(context, line.name, rupees(line.price)),
            const SizedBox(height: AppSpacing.space3),
            moneyRow(context, 'Service charges', rupees(serviceCharges)),
            moneyRow(context, 'Inspection charges', rupees(inspectionCharges)),
            moneyRow(context, 'Total', rupees(total), strong: true),
          ],
        ),
      ),
    );
  }
}

class _ProviderPaidScreen extends StatelessWidget {
  const _ProviderPaidScreen();

  @override
  Widget build(BuildContext context) {
    final state = context.watch<EmergencyRequestState>();
    final name = state.providerPaidBy;
    return _FlowFrame(
      title: 'Payment received',
      fill: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Spacer(),
          const Icon(
            Icons.check_circle_rounded,
            color: AppColors.green,
            size: 64,
          ),
          const SizedBox(height: AppSpacing.space4),
          Text(
            state.providerPaidText ?? '',
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.headlineLarge?.copyWith(
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
          if(name != null) ...[
            const SizedBox(height: AppSpacing.space2),
            Text(
              'From $name',
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodyLarge,
            ),
          ],
          const Spacer(),
          _PressScale(
            child: _ActionButton(
              label: 'Back to home',
              onPressed: () {
                state.goTo(EmergencyScreen.providerDashboard);
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _RequestsScreen extends StatefulWidget {
  const _RequestsScreen();

  @override
  State<_RequestsScreen> createState() => _RequestsScreenState();
}

class _RequestsScreenState extends State<_RequestsScreen>
    with SingleTickerProviderStateMixin {
  bool showEmergency = true;
  late final AnimationController swap = AnimationController.unbounded(
    vsync: this,
    value: 1,
  );

  @override
  void dispose() {
    swap.dispose();
    super.dispose();
  }

  void choose(bool emergency) {
    if(emergency == showEmergency) {
      return;
    }
    setState(() {
      showEmergency = emergency;
    });
    swap.value = 0;
    swap.animateWith(SpringSimulation(_settleSpring, 0, 1, 0));
  }

  Widget half(BuildContext context, String label, bool emergency) {
    final selected = showEmergency == emergency;
    return Expanded(
      child: _PressScale(
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () {
            choose(emergency);
          },
          child: Container(
            height: 44,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: selected ? AppColors.blue : const Color(0x00000000),
              borderRadius: BorderRadius.circular(AppRadius.sm),
              boxShadow: selected
                  ? const [
                      BoxShadow(
                        color: Color(0x3317365D),
                        blurRadius: 8,
                        offset: Offset(0, 2),
                      ),
                    ]
                  : null,
            ),
            child: Text(
              label,
              style: Theme.of(context).textTheme.labelLarge?.copyWith(
                color: selected ? AppColors.surface : AppColors.ink,
              ),
            ),
          ),
        ),
      ),
    );
  }

  List<T> newestFirst<T>(List<T> items, DateTime? Function(T item) madeAt) {
    final indexed = items.indexed.toList();
    indexed.sort((left, right) {
      final leftAt = madeAt(left.$2);
      final rightAt = madeAt(right.$2);
      if(leftAt != null && rightAt != null) {
        return rightAt.compareTo(leftAt);
      }
      if(leftAt != null) {
        return -1;
      }
      if(rightAt != null) {
        return 1;
      }
      return right.$1.compareTo(left.$1);
    });
    return [for(final item in indexed) item.$2];
  }

  List<Widget> emergencyCards(EmergencyRequestState state) {
    final shown = newestFirst(
      [
        for(final request in state.emergencyRequests)
          if(request.status == 'COMPLETED' || request.status == 'QUEUED' ||
              state.canOpenEmergency(request.id, request.status)) request,
      ],
      (request) => request.madeAt,
    );
    return [
      for(final request in shown)
        _requestLink(
          state.canOpenEmergency(request.id, request.status)
              ? () => state.openSavedCallerRequest(request.id, emergency: true)
              : null,
          _EmergencyRequestCard(
            title: request.happened?.trim().isNotEmpty == true
                ? request.happened!.trim()
                : 'Emergency request',
            status: request.status,
            people: request.people,
            address: request.address ?? '',
            madeAt: request.madeAt,
            details: request.details,
          ),
        ),
    ];
  }

  List<Widget> domesticCards(EmergencyRequestState state) {
    final shown = newestFirst(
      [
        for(final entry in state.domesticHistory)
          if(entry.status != 'Ongoing' ||
              state.canOpenDomestic(entry.id, entry.status)) entry,
      ],
      (entry) => entry.madeAt,
    );
    return [
      for(final entry in shown)
        _requestLink(
          state.canOpenDomestic(entry.id, entry.status)
              ? () => state.openSavedCallerRequest(entry.id, emergency: false)
              : null,
          _DomesticRequestCard(
            trade: entry.trade,
            status: entry.status,
            issue: entry.issue,
            address: entry.address,
            owed: entry.owed,
            madeAt: entry.madeAt,
            photos: state.historyPhotos[entry.id]?.isNotEmpty == true
                ? JobPhotoList.booking(entry.id, state.historyPhotos[entry.id]!) : null,
          ),
        ),
    ];
  }

  Widget _requestLink(VoidCallback? onTap, Widget card) {
    if(onTap == null) {
      return card;
    }
    return InkWell(onTap: onTap, child: card);
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<EmergencyRequestState>();
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final cards = showEmergency ? emergencyCards(state) : domesticCards(state);

    return _FlowFrame(
      title: 'Requests',
      tab: _UserTab.requests,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            padding: const EdgeInsets.all(4),
            decoration: BoxDecoration(
              color: AppColors.soft,
              borderRadius: BorderRadius.circular(AppRadius.md),
            ),
            child: Row(
              children: [
                half(context, 'Emergency', true),
                half(context, 'Domestic', false),
              ],
            ),
          ),
          const SizedBox(height: AppSpacing.space4),
          if(state.openingRequest)
            const Center(child: CircularProgressIndicator()),
          if(state.openRequestNotice case final notice?)
            _ErrorNotice(message: notice),
          AnimatedBuilder(
            animation: swap,
            builder: (context, child) {
              if(reduceMotion) {
                return Opacity(
                  opacity: swap.value.clamp(0.0, 1.0),
                  child: child,
                );
              }
              return Transform.translate(
                offset: Offset((1 - swap.value) * (showEmergency ? -24 : 24), 0),
                child: child,
              );
            },
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if(cards.isEmpty)
                  Text(
                    showEmergency
                        ? 'No emergency request yet.'
                        : 'No domestic request yet.',
                    style: Theme.of(context).textTheme.bodyLarge
                        ?.copyWith(color: AppColors.muted),
                  ),
                for(final card in cards) ...[
                  card,
                  const SizedBox(height: AppSpacing.space3),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _ProviderDashboardScreen extends StatefulWidget {
  const _ProviderDashboardScreen();

  @override
  State<_ProviderDashboardScreen> createState() =>
      _ProviderDashboardScreenState();
}

class _ProviderDashboardScreenState extends State<_ProviderDashboardScreen> {
  String? typedFee;
  DateTime _finishedDay = dateOnly(DateTime.now());

  List<Widget> providerLoadNotes(
    BuildContext context,
    EmergencyRequestState state,
  ) {
    return [
      if(state.providersLoading)
        const Center(child: CircularProgressIndicator()),
      if(state.providersError != null) ...[
        _ErrorNotice(message: state.providersError!),
        const SizedBox(height: AppSpacing.space3),
        _SecondaryButton(label: 'Try again', onPressed: state.loadProviders),
        const SizedBox(height: AppSpacing.space3),
      ],
    ];
  }

  Widget pickProfile(BuildContext context, EmergencyRequestState state) {
    if(state.providerDemo) {
      return demoProviderList(context, state);
    }
    if(state.providerTrade == null) {
      return tradeQuestion(context, state);
    }
    return confirmBusiness(context, state);
  }

  Widget tradeQuestion(BuildContext context, EmergencyRequestState state) {
    return _FlowFrame(
      title: 'Your trade',
      onBack: state.leaveProviderMode,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'What work do you do?',
            style: Theme.of(context).textTheme.headlineMedium,
          ),
          const SizedBox(height: AppSpacing.space4),
          ...providerLoadNotes(context, state),
          for(final trade in state.providerTradeNames) ...[
            _ProfileRow(
              label: trade,
              onPressed: () {
                state.chooseProviderTrade(trade);
              },
            ),
            const SizedBox(height: AppSpacing.space2),
          ],
        ],
      ),
    );
  }

  Widget confirmBusiness(BuildContext context, EmergencyRequestState state) {
    final trade = state.providerTrade ?? '';
    final matches = state.providersForSignInTrade(trade);
    final waiting = state.providersLoading && state.providers.isEmpty;

    return _FlowFrame(
      title: 'Your business',
      onBack: state.leaveProviderMode,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Is this you?',
            style: Theme.of(context).textTheme.headlineMedium,
          ),
          const SizedBox(height: AppSpacing.space4),
          ...providerLoadNotes(context, state),
          if(!waiting && matches.length == 1) ...[
            _ProfileRow(
              label:
                  '${matches.first.name}\n${matches.first.specialisationName ?? 'Provider'}',
              trailing: '',
            ),
            const SizedBox(height: AppSpacing.space3),
            _ActionButton(
              label: 'Yes, continue',
              onPressed: () {
                state.chooseProviderProfile(matches.first);
              },
            ),
          ],
          if(!waiting && matches.isEmpty && state.providersError == null)
            Text(
              'No $trade is signed up yet.',
              style: Theme.of(context).textTheme.bodyLarge
                  ?.copyWith(color: AppColors.muted),
            ),
          if(!waiting && matches.length > 1)
            Text(
              'More than one business does this work, so this screen cannot pick one.',
              style: Theme.of(context).textTheme.bodyLarge
                  ?.copyWith(color: AppColors.muted),
            ),
          const SizedBox(height: AppSpacing.space3),
          _SecondaryButton(
            label: 'Choose a different trade',
            onPressed: state.clearProviderTrade,
          ),
        ],
      ),
    );
  }

  Widget demoProviderList(BuildContext context, EmergencyRequestState state) {
    const demoOrder = [
      'Kashif electric wala',
      'Qasim Mistri',
      'Ali plumber',
      'muzammil ac repairs',
      'ahsan plumbing',
      'Khan Repairs and Installations',
    ];
    int demoRank(ProviderRow provider) {
      final index = demoOrder.indexOf(provider.name);
      return index == -1 ? demoOrder.length : index;
    }

    final shownProviders = [...state.providers]
      ..sort((a, b) => demoRank(a).compareTo(demoRank(b)));

    return _FlowFrame(
      title: 'Demo: act as a provider',
      onBack: state.leaveProviderMode,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Select a provider to test.',
            style: Theme.of(context).textTheme.headlineMedium,
          ),
          const SizedBox(height: AppSpacing.space4),
          ...providerLoadNotes(context, state),
          for(final provider in shownProviders) ...[
            _DemoProviderRow(
              name: provider.name,
              trade: provider.specialisationName ?? 'Provider',
              onPressed: () {
                state.chooseProviderProfile(provider);
              },
            ),
            const SizedBox(height: AppSpacing.space2),
          ],
        ],
      ),
    );
  }

  bool _jobIsSettled(DomesticBooking job) {
    return job.finishedAt != null || job.finalTotal != null ||
        job.receiptStatus == 'ACCEPTED' ||
        job.receiptStatus == 'DECLINED';
  }

  DateTime _shownFinishedAt(DomesticBooking job) {
    final finishedAt = job.finishedAt;
    if(finishedAt == null) {
      return dateOnly(DateTime.now());
    }
    return dateOnly(finishedAt.toLocal());
  }

  bool _onFinishedDay(DomesticBooking job) {
    return _shownFinishedAt(job) == dateOnly(_finishedDay);
  }

  Future<void> _pickFinishedDay() async {
    final picked = await showDialog<DateTime>(
      context: context,
      builder: (context) {
        var pending = _finishedDay;
        return StatefulBuilder(
          builder: (context, setDialogState) {
            final onToday = dateOnly(pending) == dateOnly(DateTime.now());
            return Dialog(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(
                  AppSpacing.space2,
                  AppSpacing.space3,
                  AppSpacing.space2,
                  AppSpacing.space2,
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      children: [
                        IconButton(
                          onPressed: () {
                            setDialogState(() {
                              pending = dateOnly(
                                pending.subtract(const Duration(days: 1)),
                              );
                            });
                          },
                          icon: const Icon(Icons.chevron_left_rounded),
                        ),
                        Expanded(
                          child: Text(
                            finishedDayLabel(pending),
                            textAlign: TextAlign.center,
                            style: Theme.of(context).textTheme.labelLarge,
                          ),
                        ),
                        IconButton(
                          key: const Key('finished-next-day'),
                          onPressed: onToday
                              ? null
                              : () {
                                  setDialogState(() {
                                    pending = dateOnly(
                                      pending.add(const Duration(days: 1)),
                                    );
                                  });
                                },
                          icon: const Icon(Icons.chevron_right_rounded),
                        ),
                      ],
                    ),
                    Row(
                      children: [
                        TextButton(
                          onPressed: () {
                            Navigator.pop(context);
                          },
                          child: const Text('Cancel'),
                        ),
                        const Spacer(),
                        TextButton(
                          onPressed: () {
                            Navigator.pop(context, dateOnly(pending));
                          },
                          child: const Text('OK'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
    if(picked == null || !mounted) {
      return;
    }
    setState(() {
      _finishedDay = picked;
    });
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<EmergencyRequestState>();
    final provider = state.providerProfile;
    if(provider == null) {
      return pickProfile(context, state);
    }

    final offline = state.providerDuty == ProviderDuty.offline;
    final onJob = state.providerDuty == ProviderDuty.onJob;
    final (dutyLabel, dutyColor) = switch(state.providerDuty) {
      ProviderDuty.available => ('Available', AppColors.green),
      ProviderDuty.offline => ('Offline', AppColors.muted),
      ProviderDuty.onJob => ('On a job', AppColors.blue),
    };
    final savedFee = provider.inspectionFee.toStringAsFixed(0);
    final incoming = state.incomingJobs;
    final accepted = state.acceptedJobs;
    final finished = [
      for(final job in accepted)
        if(job.requestId != state.activeJobId && _jobIsSettled(job)) job,
    ];

    final plateColor = switch(state.providerDuty) {
      ProviderDuty.available => AppColors.green,
      ProviderDuty.offline => AppColors.muted,
      ProviderDuty.onJob => AppColors.blue,
    };
    return _FlowFrame(
      title: 'Provider dashboard',
      plainChrome: true,
      onBack: state.hasSession && Platform.isAndroid
          ? SystemNavigator.pop
          : state.leaveProviderMode,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Container(
                width: 64,
                height: 64,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: plateColor.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Icon(Icons.person_outline, color: plateColor, size: 30),
              ),
              const SizedBox(width: AppSpacing.space4),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(provider.name, style: _sectionTitle(context)),
                    const SizedBox(height: AppSpacing.space1),
                    Text(
                      provider.specialisationName ?? 'Provider',
                      style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                        color: AppColors.muted,
                        height: 1.35,
                      ),
                    ),
                    _StarRating(
                      rating: provider.rating,
                      style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                        color: AppColors.muted,
                        height: 1.35,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.space3),
          Align(
            alignment: Alignment.centerLeft,
            child: Container(
              padding: const EdgeInsets.symmetric(
                horizontal: AppSpacing.space3,
                vertical: AppSpacing.space1,
              ),
              decoration: BoxDecoration(
                color: dutyColor.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(99),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 8,
                    height: 8,
                    decoration: BoxDecoration(
                      color: dutyColor,
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: AppSpacing.space2),
                  Text(
                    dutyLabel,
                    style: Theme.of(context).textTheme.labelSmall?.copyWith(
                      color: dutyColor,
                      fontWeight: FontWeight.w600,
                      letterSpacing: 0.2,
                    ),
                  ),
                ],
              ),
            ),
          ),
          if(!onJob) ...[
            const SizedBox(height: AppSpacing.space4),
            if(offline)
              _PressScale(
                child: _ActionButton(
                  label: 'Tap to go online',
                  onPressed: () {
                    state.setProviderOnline(true);
                  },
                ),
              )
            else
              _InsetGroup(
                children: [
                  _InsetRow(
                    label: 'Tap to go offline',
                    showChevron: false,
                    onPressed: () {
                      state.setProviderOnline(false);
                    },
                  ),
                ],
              ),
          ],
          if(onJob && state.activeJobId != null) ...[
            const SizedBox(height: AppSpacing.space4),
            _ActionButton(label: 'Resume current job', onPressed: state.resumeProviderJob),
            const SizedBox(height: AppSpacing.space2),
            _SecondaryButton(
              label: 'Mark available',
              onPressed: state.providerJobActionPending ? null : state.markProviderAvailable,
            ),
          ],
          const SizedBox(height: AppSpacing.space5),
          _providerSectionLabel(context, 'INSPECTION FEE'),
          const SizedBox(height: AppSpacing.space2),
          _InsetGroup(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  AppSpacing.space4,
                  AppSpacing.space2,
                  AppSpacing.space4,
                  AppSpacing.space2,
                ),
                child: TextFormField(
                  key: ValueKey('fee-${provider.id}'),
                  initialValue: savedFee,
                  keyboardType: TextInputType.number,
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                  style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                  onChanged: (value) {
                    typedFee = value;
                  },
                  decoration: const InputDecoration(
                    labelText: 'Inspection fee (Rs.)',
                    border: InputBorder.none,
                    enabledBorder: InputBorder.none,
                    focusedBorder: UnderlineInputBorder(
                      borderSide: BorderSide(color: AppColors.focus, width: 1.5),
                    ),
                    filled: false,
                    isDense: true,
                  ),
                ),
              ),
              _InsetRow(
                label: 'Save fee',
                showChevron: false,
                onPressed: () {
                  state.saveInspectionFee(typedFee ?? savedFee);
                },
              ),
            ],
          ),
          if(state.domesticNotice != null) ...[
            const SizedBox(height: AppSpacing.space3),
            Text(
              state.domesticNotice!,
              style: Theme.of(context).textTheme.bodyLarge,
            ),
          ],
          const SizedBox(height: AppSpacing.space5),
          if(offline) ...[
            Text(
              'You are offline.',
              style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                color: AppColors.muted,
                height: 1.4,
              ),
            ),
            const SizedBox(height: AppSpacing.space2),
          ],
          _InsetGroup(
            children: [
              _InsetRow(
                label: 'Incoming requests',
                count: incoming.isEmpty ? null : incoming.length,
                onPressed: state.openIncomingRequests,
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.space5),
          Row(
            children: [
              _providerSectionLabel(context, 'FINISHED'),
              const Spacer(),
              InkWell(
                onTap: _pickFinishedDay,
                borderRadius: BorderRadius.circular(8),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 44),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: AppSpacing.space2),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(
                          Icons.access_time_rounded,
                          size: 18,
                          color: AppColors.ink,
                        ),
                        const SizedBox(width: AppSpacing.space2),
                        Text(
                          finishedDayLabel(_finishedDay),
                          style: Theme.of(context).textTheme.labelLarge?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.space2),
          if(finished.where(_onFinishedDay).isEmpty)
            Text(
              'No finished jobs.',
              style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                color: AppColors.muted,
                height: 1.4,
              ),
            )
          else
            _InsetGroup(
              children: [
                for(final job in finished)
                  if(_onFinishedDay(job))
                    _InsetRow(
                      label: _typeAndNote(job.description).$1,
                      dateLabel: fullDateLabel(_shownFinishedAt(job)),
                      note: _typeAndNote(job.description).$2,
                      status: 'Finished',
                      statusColor: AppColors.green,
                      onPressed: () {
                        state.openFinishedJob(job.requestId);
                      },
                    ),
              ],
            ),
          const SizedBox(height: AppSpacing.space5),
          _GroupedLinks(
            links: [
              _GroupedLink('Refresh jobs', state.loadProviderJobs),
              _GroupedLink('Sign out', state.signOutProvider),
            ],
          ),
        ],
      ),
    );
  }
}

class _ProviderIncomingScreen extends StatefulWidget {
  const _ProviderIncomingScreen();

  @override
  State<_ProviderIncomingScreen> createState() => _ProviderIncomingScreenState();
}

class _ProviderIncomingScreenState extends State<_ProviderIncomingScreen> {
  bool _scheduled = false;

  String _scheduledJobLabel(BuildContext context, DateTime scheduledAt) {
    final local = scheduledAt.toLocal();
    final localizations = MaterialLocalizations.of(context);
    final date = localizations.formatMediumDate(local);
    final time = localizations.formatTimeOfDay(TimeOfDay.fromDateTime(local));
    return 'Scheduled for $date at $time';
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<EmergencyRequestState>();
    final jobs = _scheduled ? state.scheduledJobs : state.incomingJobs;
    final textTheme = Theme.of(context).textTheme;

    return _FlowFrame(
      title: 'Incoming requests',
      plainChrome: true,
      onBack: () {
        state.goTo(EmergencyScreen.providerDashboard);
      },
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SegmentedButton<bool>(
            segments: const [
              ButtonSegment(value: false, label: Text('Incoming')),
              ButtonSegment(value: true, label: Text('Scheduled')),
            ],
            selected: {_scheduled},
            showSelectedIcon: false,
            onSelectionChanged: (selection) => setState(() => _scheduled = selection.single),
          ),
          const SizedBox(height: AppSpacing.space4),
          if(state.domesticNotice case final notice?) ...[
            _ErrorNotice(message: notice),
            const SizedBox(height: AppSpacing.space3),
          ],
          if(jobs.isEmpty)
            Text(
              _scheduled ? 'No scheduled requests.' : 'No new requests.',
              style: textTheme.bodyLarge?.copyWith(
                color: AppColors.muted,
                height: 1.4,
              ),
            ),
          for(final job in jobs) ...[
            Material(
              color: AppColors.surface,
              borderRadius: BorderRadius.circular(14),
              child: Padding(
                padding: const EdgeInsets.all(AppSpacing.space4),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _typeAndNote(job.description).$1,
                      style: textTheme.labelLarge?.copyWith(
                        fontWeight: FontWeight.w700,
                        height: 1.3,
                      ),
                    ),
                    const SizedBox(height: AppSpacing.space2),
                    Text(
                      job.address,
                      style: textTheme.bodyLarge?.copyWith(height: 1.4),
                    ),
                    if(_typeAndNote(job.description).$2 != null) ...[
                      const SizedBox(height: AppSpacing.space2),
                      Text(
                        _typeAndNote(job.description).$2!,
                        style: textTheme.bodyLarge?.copyWith(
                          color: AppColors.muted,
                          height: 1.4,
                        ),
                      ),
                    ],
                    if(job.scheduledAt case final scheduledAt?) ...[
                      const SizedBox(height: AppSpacing.space2),
                      FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: AlignmentDirectional.centerStart,
                        child: Text(
                          _scheduledJobLabel(context, scheduledAt),
                          maxLines: 1,
                          softWrap: false,
                          style: textTheme.bodyLarge?.copyWith(
                            color: AppColors.muted,
                            height: 1.4,
                          ),
                        ),
                      ),
                    ],
                    if (job.photoIds.isNotEmpty) JobPhotoList.booking(job.requestId, job.photoIds),
                    const SizedBox(height: AppSpacing.space4),
                    if(_scheduled)
                      _ActionButton(
                        label: 'Start job',
                        onPressed: state.activeJobId != null || state.providerJobActionPending
                            ? null : () => state.startScheduledJob(job.requestId),
                      )
                    else Row(
                      children: [
                        Expanded(
                          child: _ActionButton(
                            label: 'Accept',
                            color: AppColors.green,
                            onPressed: state.providerJobActionPending ? null : () {
                              state.acceptIncomingJob(job.requestId);
                            },
                          ),
                        ),
                        const SizedBox(width: AppSpacing.space3),
                        Expanded(
                          child: _PressScale(
                            child: _SecondaryButton(
                              label: 'Decline',
                              onPressed: () {
                                state.declineIncomingJob(job.requestId);
                              },
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: AppSpacing.space3),
          ],
        ],
      ),
    );
  }
}

class _ProviderRequestScreen extends StatelessWidget {
  const _ProviderRequestScreen();

  @override
  Widget build(BuildContext context) {
    final state = context.watch<EmergencyRequestState>();
    final job = state.openedJob;
    final pending = job?.status == 'PENDING';
    final String? reason;
    if(job == null) {
      reason = 'This request is no longer on this phone.';
    }
    else if(!pending) {
      reason = 'This request was already accepted.';
    }
    else {
      reason = null;
    }

    return _FlowFrame(
      title: 'Request details',
      onBack: () {
        state.goTo(EmergencyScreen.providerDashboard);
      },
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if(job != null) ...[
            _InfoCard(
              title: job.specialisationName ?? 'Job request',
              subtitle: 'Customer: ${job.userName ?? 'name not sent'}',
              icon: Icons.handyman_rounded,
            ),
            const SizedBox(height: AppSpacing.space3),
            _InfoCard(
              title: 'Problem',
              subtitle: _jobLines(job.description),
              icon: Icons.description_outlined,
            ),
            const SizedBox(height: AppSpacing.space3),
            _InfoCard(
              title: 'Location',
              subtitle: job.address,
              icon: Icons.location_on_rounded,
            ),
            const SizedBox(height: AppSpacing.space3),
            Text(
              'Inspection fee: ${job.inspectionFee == null ? 'not sent' : 'Rs. ${job.inspectionFee!.toStringAsFixed(0)}'}',
              style: Theme.of(context).textTheme.labelLarge,
            ),
          ],
          if(state.domesticNotice != null) ...[
            const SizedBox(height: AppSpacing.space4),
            _ErrorNotice(message: state.domesticNotice!),
          ],
          if(reason != null) ...[
            const SizedBox(height: AppSpacing.space4),
            Text(reason, style: Theme.of(context).textTheme.bodyLarge),
          ],
          const SizedBox(height: AppSpacing.space5),
          if(pending) ...[
            _ActionButton(
              label: 'Accept job',
              color: AppColors.green,
              onPressed: state.providerJobActionPending ? null : state.acceptJob,
            ),
            const SizedBox(height: AppSpacing.space3),
          ],
          if(pending)
            _SecondaryButton(
              label: 'Decline',
              onPressed: state.declineJob,
            ),
        ],
      ),
    );
  }
}

class _ProviderAcceptedScreen extends StatelessWidget {
  const _ProviderAcceptedScreen();

  @override
  Widget build(BuildContext context) {
    final state = context.watch<EmergencyRequestState>();
    final job = state.activeJob;
    final pieces = job?.description.split(' · ') ?? const <String>[];
    final note = pieces.skip(1).join('\n');

    return _FlowFrame(
      title: 'Job accepted',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if(pieces.isNotEmpty) ...[
            const SizedBox(height: AppSpacing.space3),
            _InfoCard(
              title: 'Problem',
              subtitle: pieces.first,
              icon: Icons.description_outlined,
            ),
          ],
          if(note.isNotEmpty) ...[
            const SizedBox(height: AppSpacing.space3),
            _InfoCard(
              title: 'Note',
              subtitle: note,
              icon: Icons.notes_rounded,
            ),
          ],
          const SizedBox(height: AppSpacing.space5),
          _ActionButton(
            label: 'Start job',
            color: AppColors.green,
            onPressed: () {
              state.startProviderWork();
              state.goTo(EmergencyScreen.providerJob);
            },
          ),
        ],
      ),
    );
  }
}

class _ProviderJobScreen extends StatefulWidget {
  const _ProviderJobScreen();

  @override
  State<_ProviderJobScreen> createState() => _ProviderJobScreenState();
}

class _ProviderJobScreenState extends State<_ProviderJobScreen> {
  @override
  Widget build(BuildContext context) {
    final state = context.watch<EmergencyRequestState>();
    final finishedJob = state.finishedJob;
    if(state.finishedJobId != null) {
      return _FlowFrame(
        title: 'Finished job',
        onBack: state.closeFinishedJob,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _InfoCard(
              title: finishedJob?.specialisationName ?? 'Job',
              subtitle: finishedJob == null
                  ? 'This job is no longer on this phone.'
                  : '${finishedJob.userName ?? 'Customer'}\n${finishedJob.address}',
              icon: Icons.handyman_rounded,
            ),
            if(finishedJob != null) ...[
              const SizedBox(height: AppSpacing.space3),
              _InfoCard(
                title: 'Problem',
                subtitle: _jobLines(finishedJob.description),
                icon: Icons.description_outlined,
              ),
              if(finishedJob.finalTotal != null) ...[
                const SizedBox(height: AppSpacing.space3),
                Text(
                  'Price: Rs. ${finishedJob.finalTotal!.toStringAsFixed(0)}',
                  style: Theme.of(context).textTheme.labelLarge,
                ),
              ],
            ],
          ],
        ),
      );
    }
    return _FlowFrame(
      title: 'Active job',
      onBack: () {
        state.goTo(EmergencyScreen.providerDashboard);
      },
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const TextField(
            minLines: 2,
            maxLines: 3,
            decoration: InputDecoration(
              labelText: 'Provider notes',
              hintText: 'Notes about the job',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: AppSpacing.space3),
          _SecondaryButton(
            label: 'Upload photos',
            onPressed: () {},
          ),
          const SizedBox(height: AppSpacing.space5),
          _ActionButton(
            label: 'Complete job',
            color: AppColors.green,
            onPressed: state.finishProviderWork,
          ),
        ],
      ),
    );
  }
}

class _ProviderScanScreen extends StatefulWidget {
  const _ProviderScanScreen();

  @override
  State<_ProviderScanScreen> createState() => _ProviderScanScreenState();
}

class _ProviderScanScreenState extends State<_ProviderScanScreen> {
  Widget cameraProblem(BuildContext context) {
    return ColoredBox(
      color: AppColors.surface,
      child: Center(
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.space4),
          child: Text(
            'The camera is needed to scan the code.',
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.bodyLarge,
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<EmergencyRequestState>();
    return _FlowFrame(
      title: 'Scan QR code',
      onBack: state.leaveProviderScan,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(AppRadius.lg),
            child: SizedBox(
              height: 360,
              child: MobileScanner(
                onDetect: (capture) {
                  for(final barcode in capture.barcodes) {
                    final code = barcode.rawValue;
                    if(barcode.format == BarcodeFormat.qrCode && code != null && code.isNotEmpty) {
                      unawaited(state.submitPresenceScan(code));
                      break;
                    }
                  }
                },
                errorBuilder: (context, _) => cameraProblem(context),
              ),
            ),
          ),
          if(state.presenceChecking || state.presenceNotice != null) ...[
            const SizedBox(height: AppSpacing.space4),
            Semantics(
              liveRegion: true,
              child: Text(
                state.presenceNotice ?? 'Checking the QR code…',
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.bodyLarge,
              ),
            ),
            if(state.presenceNotice != null) ...[
              const SizedBox(height: AppSpacing.space2),
              Center(
                child: _SecondaryButton(
                  label: 'Try again',
                  onPressed: () => state.showPresenceNotice(null),
                ),
              ),
            ],
          ],
        ],
      ),
    );
  }
}

class _PresenceCodeScreen extends StatefulWidget {
  const _PresenceCodeScreen({super.key});

  @override
  State<_PresenceCodeScreen> createState() => _PresenceCodeScreenState();
}

class _PresenceCodeScreenState extends State<_PresenceCodeScreen>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  static const double qrSize = 220;
  late final AnimationController entrance = AnimationController.unbounded(
    vsync: this,
  );
  Timer? countdown;
  DateTime? expiresAt;
  QrCode? qr;
  String? generationError;
  var generating = false;
  var started = false;
  var leaving = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_setPresenceScreenSecure(true));
    unawaited(generateCode());
  }

  Future<void> generateCode() async {
    if(generating || leaving || remainingMicroseconds != 0) return;
    final state = context.read<EmergencyRequestState>();
    setState(() {
      generating = true;
      generationError = null;
    });
    try {
      final issued = await state.requestPresenceCode();
      if(!mounted || leaving) return;
      final image = QrValidator.validate(data: issued.code).qrCode;
      if(image == null) {
        throw const ApiException('The code could not be loaded. Try again.');
      }
      setState(() {
        qr = image;
        expiresAt = issued.expiresAt;
        generating = false;
      });
      scheduleCountdown();
    } catch (error) {
      if(!mounted || leaving) return;
      setState(() {
        generating = false;
        generationError = error is ApiException
            ? error.message
            : 'The code could not be loaded. Try again.';
      });
    }
  }

  int get remainingMicroseconds => math.max(
    0,
    expiresAt?.difference(DateTime.now()).inMicroseconds ?? 0,
  );

  void scheduleCountdown() {
    countdown?.cancel();
    final remaining = remainingMicroseconds;
    if(remaining == 0) return;
    const second = Duration.microsecondsPerSecond;
    // Redraw at the next whole second, or at expiry for the final tick.
    countdown = Timer(Duration(microseconds: (remaining - 1) % second + 1), () {
      setState(() {});
      scheduleCountdown();
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if(state == AppLifecycleState.resumed) {
      setState(() {});
      scheduleCountdown();
    } else {
      countdown?.cancel();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if(started) {
      return;
    }
    started = true;
    settle(1);
  }

  TickerFuture settle(double target) {
    if(MediaQuery.disableAnimationsOf(context)) {
      return entrance.animateTo(
        target,
        duration: const Duration(milliseconds: 200),
      );
    }
    return entrance.animateWith(
      SpringSimulation(_presenceSpring, entrance.value, target, entrance.velocity),
    );
  }

  Future<void> leave(EmergencyRequestState state) async {
    if(leaving) {
      return;
    }
    leaving = true;
    await settle(0);
    if(mounted) {
      state.leavePresence();
    }
  }

  @override
  void dispose() {
    unawaited(_setPresenceScreenSecure(false));
    WidgetsBinding.instance.removeObserver(this);
    countdown?.cancel();
    entrance.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<EmergencyRequestState>();
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final name = state.domesticBooking?.userName?.trim() ?? '';
    final initial = name.isEmpty ? '' : name.characters.first.toUpperCase();
    final image = qr;
    final textTheme = Theme.of(context).textTheme;
    final seconds = (remainingMicroseconds / Duration.microsecondsPerSecond).ceil();
    final countdownOrButton = Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        IndexedStack(
          alignment: Alignment.center,
          index: generating ? 2 : seconds > 0 ? 0 : 1,
          children: [
            Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  'The qr code will expire in:',
                  textAlign: TextAlign.center,
                  style: textTheme.bodyMedium,
                ),
                const SizedBox(height: AppSpacing.space1),
                Text(
                  '${seconds}s',
                  style: textTheme.titleLarge?.copyWith(
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ),
            SizedBox(
              width: qrSize,
              child: FilledButton(
                onPressed: !generating && seconds == 0 ? generateCode : null,
                style: FilledButton.styleFrom(
                  backgroundColor: AppColors.blue,
                  minimumSize: const Size(0, 48),
                ),
                child: const Text('Generate new QR code', textAlign: TextAlign.center),
              ),
            ),
            const Text('Generating QR code…', textAlign: TextAlign.center),
          ],
        ),
        if(generationError case final message?) ...[
          const SizedBox(height: AppSpacing.space2),
          Semantics(
            liveRegion: true,
            child: Text(message, textAlign: TextAlign.center, style: textTheme.bodyMedium),
          ),
        ],
      ],
    );

    final card = Stack(
      clipBehavior: Clip.none,
      alignment: Alignment.topCenter,
      children: [
        Container(
          margin: const EdgeInsets.only(top: 36),
          padding: const EdgeInsets.fromLTRB(
            AppSpacing.space4,
            48,
            AppSpacing.space4,
            AppSpacing.space5,
          ),
          decoration: BoxDecoration(
            color: AppColors.surface,
            borderRadius: BorderRadius.circular(24),
            boxShadow: const [
              BoxShadow(
                color: Color(0x1F000000),
                blurRadius: 24,
                offset: Offset(0, 8),
              ),
            ],
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                name,
                textAlign: TextAlign.center,
                style: textTheme.titleLarge?.copyWith(
                  fontWeight: FontWeight.w700,
                  letterSpacing: -0.3,
                ),
              ),
              const SizedBox(height: AppSpacing.space4),
              SizedBox.square(
                dimension: qrSize,
                child: image != null
                    ? QrImageView.withQr(
                        qr: image,
                        size: qrSize,
                        // Leave four white modules on each side of the symbol.
                        padding: EdgeInsets.all(qrSize * 4 / (image.moduleCount + 8)),
                        backgroundColor: AppColors.surface,
                      )
                    : generating
                        ? const Center(
                            child: CircularProgressIndicator(color: AppColors.blue),
                          )
                        : null,
              ),
              const SizedBox(height: AppSpacing.space4),
              Text(
                'Hold this up for the worker to scan.',
                textAlign: TextAlign.center,
                style: textTheme.bodyMedium?.copyWith(color: AppColors.muted),
              ),
            ],
          ),
        ),
        Container(
          width: 72,
          height: 72,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: AppColors.blue,
            shape: BoxShape.circle,
            border: Border.all(color: AppColors.surface, width: 4),
          ),
          child: Text(
            initial,
            style: textTheme.headlineSmall?.copyWith(color: AppColors.surface),
          ),
        ),
      ],
    );

    return Scaffold(
      backgroundColor: Colors.white,
      body: SafeArea(
        child: Column(
          children: [
            SizedBox(
              height: 56,
              child: Row(
                children: [
                  IconButton(
                    icon: const Icon(Icons.arrow_back_rounded),
                    tooltip: 'Back',
                    onPressed: () {
                      leave(state);
                    },
                  ),
                  Expanded(
                    child: Text(
                      'Scan QR code',
                      textAlign: TextAlign.center,
                      style: textTheme.labelLarge?.copyWith(
                        color: AppColors.ink,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  const SizedBox(width: 48),
                ],
              ),
            ),
            Expanded(
              child: LayoutBuilder(
                builder: (context, constraints) => SingleChildScrollView(
                  padding: const EdgeInsets.symmetric(horizontal: AppSpacing.space5),
                  child: ConstrainedBox(
                    constraints: BoxConstraints(minHeight: constraints.maxHeight),
                    child: Center(
                      child: AnimatedBuilder(
                        animation: entrance,
                        builder: (context, child) {
                          final t = entrance.value;
                          return Opacity(
                            opacity: t.clamp(0.0, 1.0),
                            child: Transform.translate(
                              offset: Offset(0, reduceMotion ? 0 : (1 - t) * 48),
                              child: child,
                            ),
                          );
                        },
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            card,
                            const SizedBox(height: AppSpacing.space4),
                            countdownOrButton,
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ProviderEnRouteScreen extends StatefulWidget {
  const _ProviderEnRouteScreen();

  @override
  State<_ProviderEnRouteScreen> createState() => _ProviderEnRouteScreenState();
}

class _ProviderEnRouteScreenState extends State<_ProviderEnRouteScreen> {
  var showSwipe = false;

  @override
  Widget build(BuildContext context) {
    final state = context.watch<EmergencyRequestState>();
    return _FlowFrame(
      title: 'On the way',
      onBack: () {
        state.goTo(EmergencyScreen.providerDashboard);
      },
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const _BikeTripMap(height: 360),
          const SizedBox(height: AppSpacing.space4),
          if(!showSwipe)
            _PressScale(
              child: _ActionButton(
                label: 'Arrived',
                color: AppColors.green,
                onPressed: () {
                  setState(() {
                    showSwipe = true;
                  });
                },
              ),
            )
          else
            _ArrivalSwipe(onConfirmed: state.confirmProviderArrival),
        ],
      ),
    );
  }
}

class _ArrivalSwipe extends StatefulWidget {
  const _ArrivalSwipe({required this.onConfirmed});

  final VoidCallback onConfirmed;

  @override
  State<_ArrivalSwipe> createState() => _ArrivalSwipeState();
}

class _ArrivalSwipeState extends State<_ArrivalSwipe>
    with SingleTickerProviderStateMixin {
  late final AnimationController motion = AnimationController.unbounded(
    vsync: this,
  );
  var confirmed = false;

  @override
  void dispose() {
    motion.dispose();
    super.dispose();
  }

  void settle(double target) {
    motion.animateWith(
      SpringSimulation(_pressSpring, motion.value, target, motion.velocity),
    );
  }

  @override
  Widget build(BuildContext context) {
    final travel = (MediaQuery.sizeOf(context).width - (AppSpacing.space4 * 2) - 56)
        .clamp(1.0, double.infinity);
    return SizedBox(
      key: const Key('arrival-swipe'),
      height: 56,
      child: GestureDetector(
            onHorizontalDragStart: (_) {
              if(confirmed) {
                return;
              }
              motion.stop();
            },
            onHorizontalDragUpdate: (details) {
              if(confirmed) {
                return;
              }
              motion.value = (motion.value + details.delta.dx).clamp(0.0, travel).toDouble();
            },
            onHorizontalDragEnd: (_) {
              if(confirmed) {
                return;
              }
              if(motion.value >= travel * 0.85) {
                confirmed = true;
                settle(travel.toDouble());
                widget.onConfirmed();
                return;
              }
              settle(0);
            },
            child: AnimatedBuilder(
              animation: motion,
              builder: (context, _) {
                final shift = motion.value.clamp(0.0, travel).toDouble();
                return DecoratedBox(
                  decoration: BoxDecoration(
                    color: AppColors.page,
                    borderRadius: BorderRadius.circular(AppRadius.md),
                    border: Border.all(color: AppColors.line),
                  ),
                  child: Stack(
                    children: [
                      Center(
                        child: Text(
                          'Swipe to confirm',
                          style: Theme.of(context).textTheme.labelLarge
                              ?.copyWith(color: AppColors.muted),
                        ),
                      ),
                      Positioned(
                        left: shift,
                        top: 4,
                        child: Container(
                          width: 48,
                          height: 48,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: AppColors.green,
                            borderRadius: BorderRadius.circular(AppRadius.sm),
                          ),
                          child: const Icon(
                            Icons.chevron_right_rounded,
                            color: AppColors.surface,
                          ),
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
          ),
    );
  }
}

class _BikeTripMap extends StatefulWidget {
  const _BikeTripMap({this.height});

  final double? height;

  @override
  State<_BikeTripMap> createState() => _BikeTripMapState();
}

class _BikeTripMapState extends State<_BikeTripMap> {
  final _mapController = MapController();
  var _fitted = false;

  @override
  void dispose() {
    _mapController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<EmergencyRequestState>();
    final fromLat = state.routeFromLat;
    final fromLng = state.routeFromLng;
    final toLat = state.routeToLat;
    final toLng = state.routeToLng;
    final map = fromLat == null ||
            fromLng == null ||
            toLat == null ||
            toLng == null
        ? _emptyMap(state.routeError)
        : _liveMap(
            LatLng(fromLat, fromLng),
            LatLng(toLat, toLng),
            state.routePoints,
            state.routeProgress(),
          );
    if(widget.height == null) {
      return map;
    }
    return SizedBox(height: widget.height, child: map);
  }

  Widget _emptyMap(String? error) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: AppColors.page,
              borderRadius: BorderRadius.circular(AppRadius.md),
              border: Border.all(color: AppColors.line, width: 2),
            ),
            child: const Icon(
              Icons.location_on_rounded,
              color: AppColors.blue,
              size: 42,
            ),
          ),
        ),
        if(error != null) ...[
          const SizedBox(height: AppSpacing.space3),
          _ErrorNotice(message: error),
        ],
      ],
    );
  }

  Widget _liveMap(
    LatLng start,
    LatLng destination,
    List<LatLng>? routePoints,
    double progress,
  ) {
    final points = routePoints ?? [start, destination];
    final bike = _pointAlongRoute(points, progress);
    return ClipRRect(
      borderRadius: BorderRadius.circular(AppRadius.md),
      child: DecoratedBox(
        decoration: BoxDecoration(
          border: Border.all(color: AppColors.line, width: 2),
          borderRadius: BorderRadius.circular(AppRadius.md),
        ),
        child: FlutterMap(
          mapController: _mapController,
          options: MapOptions(
            initialCenter: bike,
            initialZoom: 13,
            interactionOptions: InteractionOptions(
              flags: InteractiveFlag.drag | InteractiveFlag.flingAnimation,
              cursorKeyboardRotationOptions:
                  CursorKeyboardRotationOptions.disabled(),
              keyboardOptions: KeyboardOptions(
                enableQERotating: false,
                enableRFZooming: false,
              ),
            ),
            onMapReady: () {
              if(_fitted || Platform.environment['FLUTTER_TEST'] == 'true') {
                _fitted = true;
                return;
              }
              _fitted = true;
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if(!mounted) {
                  return;
                }
                _mapController.fitCamera(
                  CameraFit.coordinates(
                    coordinates: points,
                    padding: const EdgeInsets.all(36),
                  ),
                );
              });
            },
          ),
          children: [
            TileLayer(
              urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
              userAgentPackageName: 'com.madadplus.madad_plus_mobile',
              tileProvider: Platform.environment['FLUTTER_TEST'] == 'true'
                  ? _TestTileProvider()
                  : NetworkTileProvider(),
            ),
            PolylineLayer(
              polylines: [
                Polyline(
                  points: points,
                  strokeWidth: 4,
                  color: AppColors.blue,
                ),
              ],
            ),
            MarkerLayer(
              markers: [
                Marker(
                  point: bike,
                  width: 41,
                  height: 41,
                  child: Image.asset(
                    'assets/bike.png',
                    width: 41,
                    height: 41,
                  ),
                ),
                Marker(
                  point: destination,
                  width: 36,
                  height: 36,
                  child: const Icon(
                    Icons.location_on,
                    color: AppColors.blue,
                    size: 36,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _SecondaryButton extends StatelessWidget {
  const _SecondaryButton({required this.label, required this.onPressed});

  final String label;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 48,
      child: OutlinedButton(
        onPressed: onPressed,
        style: OutlinedButton.styleFrom(
          foregroundColor: AppColors.blue,
          side: const BorderSide(color: AppColors.line),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppRadius.sm),
          ),
        ),
        child: Text(label),
      ),
    );
  }
}

class _UserTabBar extends StatelessWidget {
  const _UserTabBar({required this.current, this.frosted = false});

  final _UserTab current;
  final bool frosted;

  @override
  Widget build(BuildContext context) {
    final blur = frosted;
    final bar = NavigationBarTheme(
      data: NavigationBarThemeData(
        iconTheme: WidgetStateProperty.resolveWith((states) {
          final selected = states.contains(WidgetState.selected);
          return IconThemeData(
            color: selected ? AppColors.blue : AppColors.ink,
          );
        }),
      ),
      child: NavigationBar(
      height: 60,
      elevation: blur ? 0 : null,
      surfaceTintColor: blur ? Colors.transparent : null,
      shadowColor: blur ? Colors.transparent : null,
      backgroundColor: blur ? const Color(0xB8FFFFFF) : AppColors.surface,
      indicatorColor: AppColors.surface,
      selectedIndex: current.index,
      labelTextStyle: WidgetStateProperty.resolveWith((states) {
        final selected = states.contains(WidgetState.selected);
        return TextStyle(
          fontSize: 11,
          fontWeight: selected ? FontWeight.w800 : FontWeight.w400,
          color: selected ? AppColors.blue : AppColors.muted,
        );
      }),
      onDestinationSelected: (index) {
        final state = context.read<EmergencyRequestState>();
        switch(_UserTab.values[index]) {
          case _UserTab.home:
            state.goTo(EmergencyScreen.home);
          case _UserTab.emergency:
            state.goTo(EmergencyScreen.emergencyType);
          case _UserTab.services:
            state.goTo(EmergencyScreen.services);
          case _UserTab.requests:
            state.goTo(EmergencyScreen.requests);
          case _UserTab.profile:
            state.goTo(EmergencyScreen.profile);
        }
      },
      destinations: const [
        NavigationDestination(icon: Icon(Icons.home_outlined), label: 'Home'),
        NavigationDestination(icon: Icon(Icons.add), label: 'Emergency'),
        NavigationDestination(icon: Icon(Icons.search), label: 'Services'),
        NavigationDestination(
          icon: Icon(Icons.grid_view_outlined),
          label: 'Requests',
        ),
        NavigationDestination(
          icon: Icon(Icons.person),
          label: 'Profile',
        ),
      ],
      ),
    );
    if(!blur) {
      return bar;
    }
    return ClipRect(
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 20, sigmaY: 20),
        child: DecoratedBox(
          decoration: const BoxDecoration(
            border: Border(top: BorderSide(color: Color(0x66FFFFFF))),
          ),
          child: bar,
        ),
      ),
    );
  }
}

class _FlowFrame extends StatelessWidget {
  const _FlowFrame({
    required this.child,
    this.title,
    this.onBack,
    this.onTitle,
    this.emergency = false,
    this.tab,
    this.plainChrome = false,
    this.fill = false,
    this.groundOpacity = 1,
    this.trailing,
    this.rightPadding = AppSpacing.space4,
  });

  final Widget child;
  final String? title;
  final VoidCallback? onBack;
  final VoidCallback? onTitle;
  final bool emergency;
  final _UserTab? tab;
  final bool plainChrome;
  final bool fill;
  final double groundOpacity;
  final Widget? trailing;
  final double rightPadding;

  TextStyle? titleStyle(BuildContext context) {
    return Theme.of(context).textTheme.labelLarge?.copyWith(
      color: plainChrome ? AppColors.ink : AppColors.blue,
      fontWeight: plainChrome ? FontWeight.w600 : FontWeight.w700,
      letterSpacing: plainChrome ? -0.2 : 0,
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: plainChrome ? const Color(0xFFF2F2F7) : AppColors.soft,
      bottomNavigationBar: tab == null
          ? null
          : _UserTabBar(current: tab!, frosted: plainChrome),
      body: SafeArea(
        child: Column(
          children: [
            if(emergency)
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(
                  vertical: AppSpacing.space2,
                ),
                color: AppColors.red,
                child: Text(
                  'EMERGENCY MODE',
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.labelSmall
                      ?.copyWith(color: AppColors.surface),
                ),
              ),
            if(title != null)
              Opacity(
                opacity: groundOpacity,
                child: SizedBox(
                  height: 56,
                  child: Row(
                    children: [
                      if(onBack != null)
                        IconButton(
                          icon: const Icon(Icons.arrow_back_rounded),
                          onPressed: onBack,
                          tooltip: 'Back',
                        )
                      else
                        const SizedBox(width: 48),
                      Expanded(
                        child: onTitle == null
                            ? Text(
                                title!,
                                textAlign: onBack == null
                                    ? TextAlign.center
                                    : TextAlign.left,
                                style: titleStyle(context),
                              )
                            : InkWell(
                                onTap: onTitle,
                                borderRadius: BorderRadius.circular(AppRadius.sm),
                                child: SizedBox(
                                  height: 44,
                                  child: Row(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    children: [
                                      Flexible(
                                        child: Text(
                                          title!,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: titleStyle(context),
                                        ),
                                      ),
                                      const Icon(
                                        Icons.expand_more_rounded,
                                        size: 20,
                                        color: AppColors.muted,
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                      ),
                      trailing ?? const SizedBox(width: 48),
                    ],
                  ),
                ),
              ),
            Expanded(
              child: fill
                  ? CustomScrollView(
                      slivers: [
                        SliverFillRemaining(
                          hasScrollBody: false,
                          child: Padding(
                            padding: const EdgeInsets.all(AppSpacing.space4),
                            child: child,
                          ),
                        ),
                      ],
                    )
                  : SingleChildScrollView(
                      padding: EdgeInsets.fromLTRB(
                        AppSpacing.space4,
                        AppSpacing.space4,
                        rightPadding,
                        AppSpacing.space4,
                      ),
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(minHeight: 620),
                        child: child,
                      ),
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ActionButton extends StatelessWidget {
  const _ActionButton({
    required this.label,
    required this.onPressed,
    this.emergency = false,
    this.color,
  });

  final String label;
  final VoidCallback? onPressed;
  final bool emergency;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final backgroundColor = color ?? (emergency ? AppColors.red : AppColors.blue);

    final button = SizedBox(
      height: emergency ? 56 : 48,
      child: ElevatedButton(
        onPressed: onPressed,
        style: ElevatedButton.styleFrom(
          backgroundColor: backgroundColor,
          foregroundColor: AppColors.surface,
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppRadius.sm),
          ),
        ),
        child: Text(label),
      ),
    );
    if(onPressed == null) {
      return button;
    }
    return _PressScale(child: button);
  }
}

class _StarRating extends StatelessWidget {
  const _StarRating({required this.rating, this.style});

  final double? rating;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) {
    final textStyle = (style ?? Theme.of(context).textTheme.bodyMedium)?.copyWith(
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    if(rating == null) {
      return Text('No rating yet', style: textStyle);
    }
    final value = rating!.toStringAsFixed(1);
    final size = (textStyle?.fontSize ?? 14) * 1.2;
    return Semantics(
      label: 'Rated $value out of 5',
      excludeSemantics: true,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.star_rounded, color: AppColors.gold, size: size),
          const SizedBox(width: AppSpacing.space1),
          Text(value, style: textStyle),
        ],
      ),
    );
  }
}

class _ProviderCard extends StatelessWidget {
  const _ProviderCard({
    super.key,
    required this.provider,
    required this.job,
    required this.distanceMetres,
    required this.distanceLoading,
    required this.selected,
    required this.onTap,
  });

  final ProviderRow provider;
  final String job;
  final double? distanceMetres;
  final bool distanceLoading;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context).textTheme;
    final line1 = (provider.addressLine1 ?? '').trim();
    final line2 = (provider.addressLine2 ?? '').trim();
    final addressLines = [
      if(line1.isNotEmpty) line1,
      if(line2.isNotEmpty) line2,
    ];
    if(addressLines.isEmpty) {
      addressLines.add('Address not added');
    }
    final radius = BorderRadius.circular(AppRadius.md);
    final calm = MediaQuery.of(context).disableAnimations;
    final detail = theme.bodyMedium?.copyWith(
      color: AppColors.muted,
      height: 1.4,
    );
    final metres = distanceMetres;

    return Semantics(
      button: true,
      selected: selected,
      child: _PressScale(
        child: Material(
          color: Colors.transparent,
          child: Ink(
            decoration: BoxDecoration(
              color: selected
                  ? AppColors.green.withValues(alpha: 0.06)
                  : AppColors.surface,
              borderRadius: radius,
              border: Border.all(
                color: selected ? AppColors.green : AppColors.line,
                width: selected ? 2 : 1,
              ),
            ),
            child: InkWell(
              borderRadius: radius,
              onTap: onTap,
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 44),
                child: Padding(
                  padding: const EdgeInsets.all(AppSpacing.space4),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              provider.name,
                              style: theme.headlineSmall?.copyWith(
                                letterSpacing: -0.3,
                                height: 1.2,
                              ),
                            ),
                            const SizedBox(height: AppSpacing.space1),
                            Text(
                              job,
                              style: detail?.copyWith(
                                color: AppColors.ink,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            for(final line in addressLines)
                              Text(line, style: detail),
                            const SizedBox(height: AppSpacing.space2),
                            Row(
                              children: [
                                _StarRating(rating: provider.rating, style: detail),
                                const SizedBox(width: AppSpacing.space2),
                                Expanded(
                                  child: distanceLoading
                                      ? Align(
                                          alignment: AlignmentDirectional.centerEnd,
                                          child: calm
                                              ? const Icon(Icons.hourglass_empty_rounded,
                                                  size: 16, semanticLabel: 'Loading distance')
                                              : const SizedBox.square(
                                                  dimension: 16,
                                                  child: CircularProgressIndicator(
                                                    strokeWidth: 2,
                                                    semanticsLabel: 'Loading distance',
                                                  ),
                                                ),
                                        )
                                      : Text(
                                          metres == null
                                              ? 'Distance unavailable'
                                              : '${(metres / 1000).toStringAsFixed(2)} km away',
                                          textAlign: TextAlign.end,
                                          style: detail,
                                        ),
                                ),
                              ],
                            ),
                            const SizedBox(height: AppSpacing.space2),
                            Text(
                              'Inspection fee: Rs. ${provider.inspectionFee.toStringAsFixed(0)}',
                              style: theme.bodyMedium?.copyWith(
                                color: AppColors.ink,
                                fontWeight: FontWeight.w600,
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                      AnimatedOpacity(
                        opacity: selected ? 1 : 0,
                        duration: calm
                            ? Duration.zero
                            : const Duration(milliseconds: 150),
                        child: const Padding(
                          padding: EdgeInsets.only(left: AppSpacing.space2),
                          child: Icon(
                            Icons.check_circle_rounded,
                            color: AppColors.green,
                            size: 24,
                          ),
                        ),
                      ),
                    ],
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

class _ChoiceCard extends StatelessWidget {
  const _ChoiceCard({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.color,
    required this.onTap,
    this.note,
    this.quiet = false,
    this.emphasis = false,
    this.homeStyle = false,
  });

  final IconData icon;
  final String title;
  final String? note;
  final String subtitle;
  final Color color;
  final VoidCallback onTap;
  final bool quiet;
  final bool emphasis;
  final bool homeStyle;

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(quiet ? 16 : AppRadius.md);
    final card = Material(
      color: AppColors.surface,
      borderRadius: radius,
      child: InkWell(
        borderRadius: radius,
        onTap: onTap,
        child: Container(
          constraints: BoxConstraints(minHeight: emphasis ? 104 : 88),
          padding: const EdgeInsets.all(AppSpacing.space4),
          decoration: BoxDecoration(
            border: quiet ? null : Border.all(color: color, width: 2),
            borderRadius: radius,
          ),
          child: Row(
            children: [
              if(quiet)
                Container(
                  width: 44,
                  height: 44,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: color.withValues(
                      alpha: homeStyle ? 0.08 : (emphasis ? 0.2 : 0.12),
                    ),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Icon(icon, color: color, size: 24),
                )
              else
                Icon(icon, color: color, size: 34),
              const SizedBox(width: AppSpacing.space3),
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                        letterSpacing: quiet ? -0.3 : 0,
                        fontWeight: homeStyle ? FontWeight.w600 : null,
                      ),
                    ),
                    if(note != null && note!.isNotEmpty)
                      Text(
                        note!,
                        style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                          letterSpacing: quiet ? -0.3 : 0,
                          fontWeight: FontWeight.w400,
                        ),
                      ),
                    const SizedBox(height: AppSpacing.space1),
                    Text(
                      subtitle,
                      style: Theme.of(context).textTheme.bodyMedium
                          ?.copyWith(color: AppColors.muted),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
    if(!quiet) {
      return card;
    }
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: radius,
        boxShadow: homeStyle ? const [
          BoxShadow(
            color: Color(0x0817212F),
            blurRadius: 12,
            offset: Offset(0, 4),
          ),
        ] : const [
          BoxShadow(
            color: Color(0x1417212F),
            blurRadius: 18,
            offset: Offset(0, 8),
          ),
        ],
      ),
      child: card,
    );
  }
}

String _requestDate(DateTime? madeAt) {
  if(madeAt == null) {
    return '';
  }
  final local = madeAt.toLocal();
  String two(int value) {
    return value.toString().padLeft(2, '0');
  }
  return '${two(local.day)}-${two(local.month)}-${two(local.year % 100)}';
}

class _EmergencyRequestCard extends StatelessWidget {
  const _EmergencyRequestCard({
    required this.title,
    required this.status,
    required this.people,
    required this.address,
    this.madeAt,
    this.details,
  });

  final String title;
  final String status;
  final int? people;
  final String address;
  final DateTime? madeAt;
  final String? details;

  @override
  Widget build(BuildContext context) {
    final finished = status == 'COMPLETED';
    final waiting = status == 'QUEUED';
    var statusWord = 'Assigned';
    var statusColor = AppColors.line;
    var statusFill = AppColors.soft;
    var statusText = AppColors.ink;
    var statusBorder = AppColors.line;
    if(finished) {
      statusWord = 'Finished';
      statusColor = AppColors.red;
      statusFill = AppColors.red;
      statusText = AppColors.surface;
      statusBorder = AppColors.red;
    }
    else if(waiting) {
      statusWord = 'Waiting';
      statusColor = AppColors.orange;
      statusFill = AppColors.orange;
      statusText = AppColors.surface;
      statusBorder = AppColors.orange;
    }
    final note = details?.trim() ?? '';
    final facts = <(String, String)>[
      if(people != null) ('People', _peopleLabel(people)),
      if(address.trim().isNotEmpty) ('Address', address.trim()),
      if(note.isNotEmpty) ('Details', note),
    ];
    final captionStyle = Theme.of(context).textTheme.labelSmall?.copyWith(
      color: AppColors.muted,
      letterSpacing: 0.2,
    );
    final valueStyle = Theme.of(context).textTheme.bodyMedium?.copyWith(
      color: AppColors.ink,
      height: 1.35,
    );

    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: AppColors.surface,
        border: Border.all(color: AppColors.line.withValues(alpha: 0.6)),
        borderRadius: BorderRadius.circular(AppRadius.lg),
        boxShadow: const [
          BoxShadow(
            color: Color(0x1417212F),
            blurRadius: 18,
            offset: Offset(0, 8),
          ),
        ],
      ),
      child: IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ColoredBox(
              color: statusColor,
              child: const SizedBox(width: 4),
            ),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.all(AppSpacing.space4),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Container(
                          width: 40,
                          height: 40,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: AppColors.blue.withValues(alpha: 0.12),
                            borderRadius: BorderRadius.circular(AppRadius.sm),
                          ),
                          child: const Icon(
                            Icons.local_hospital_rounded,
                            color: AppColors.blue,
                          ),
                        ),
                        const SizedBox(width: AppSpacing.space3),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                title,
                                style: Theme.of(context).textTheme.labelLarge
                                    ?.copyWith(letterSpacing: -0.2),
                              ),
                              if(_requestDate(madeAt).isNotEmpty)
                                Text(
                                  _requestDate(madeAt),
                                  style: Theme.of(context).textTheme.bodyMedium
                                      ?.copyWith(
                                        color: AppColors.muted,
                                        height: 1.3,
                                        fontFeatures: const [
                                          FontFeature.tabularFigures(),
                                        ],
                                      ),
                                ),
                            ],
                          ),
                        ),
                        const SizedBox(width: AppSpacing.space2),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: AppSpacing.space2,
                            vertical: AppSpacing.space1,
                          ),
                          decoration: BoxDecoration(
                            color: statusFill,
                            border: Border.all(color: statusBorder),
                            borderRadius: BorderRadius.circular(AppRadius.sm),
                          ),
                          child: Text(
                            statusWord,
                            style: Theme.of(context).textTheme.labelLarge
                                ?.copyWith(
                                  color: statusText,
                                  letterSpacing: 0.2,
                                ),
                          ),
                        ),
                      ],
                    ),
                    for(final fact in facts) ...[
                      const SizedBox(height: AppSpacing.space3),
                      Text(fact.$1, style: captionStyle),
                      const SizedBox(height: AppSpacing.space1),
                      Text(fact.$2, style: valueStyle),
                    ],
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _DomesticRequestCard extends StatelessWidget {
  const _DomesticRequestCard({
    required this.trade,
    required this.status,
    required this.issue,
    required this.address,
    required this.owed,
    this.photos,
    this.madeAt,
  });

  final String trade;
  final String status;
  final String issue;
  final String address;
  final String owed;
  final Widget? photos;
  final DateTime? madeAt;

  @override
  Widget build(BuildContext context) {
    var statusColor = AppColors.line;
    var statusFill = AppColors.soft;
    var statusWord = AppColors.ink;
    var statusBorder = AppColors.line;
    if(status == 'Completed') {
      statusColor = AppColors.green;
      statusFill = AppColors.green;
      statusWord = AppColors.surface;
      statusBorder = AppColors.green;
    }
    else if(status == 'Ongoing') {
      statusColor = AppColors.orange;
      statusFill = AppColors.orange;
      statusWord = AppColors.surface;
      statusBorder = AppColors.orange;
    }
    final parts = [
      for(final part in issue.split(' · '))
        if(part.trim().isNotEmpty) part.trim(),
    ];
    final facts = <(String, String)>[];
    if(parts.length == 1) {
      facts.add(('Problem', parts[0]));
    }
    else if(parts.length == 2) {
      facts.add(('Problem', parts[0]));
      facts.add(('Details', parts[1]));
    }
    else if(parts.length >= 3) {
      facts.add(('Problem', parts.first));
      facts.add(('Details', parts[1]));
      facts.add(('Note', parts.sublist(2).join(' ')));
    }
    final savedAddress = address.trim();
    if(savedAddress.isNotEmpty) {
      facts.add(('Address', savedAddress));
    }
    final savedOwed = owed.trim();
    const owedPrefix = 'Amount owed: ';
    if(savedOwed.startsWith(owedPrefix)) {
      final amount = savedOwed.substring(owedPrefix.length).trim();
      if(amount.isNotEmpty) {
        facts.add(('Amount owed', amount));
      }
    }
    else if(savedOwed.isNotEmpty) {
      facts.add(('Amount owed', savedOwed));
    }
    final captionStyle = Theme.of(context).textTheme.labelSmall?.copyWith(
      color: AppColors.muted,
      letterSpacing: 0.2,
    );
    final valueStyle = Theme.of(context).textTheme.bodyMedium?.copyWith(
      color: AppColors.ink,
      height: 1.35,
    );

    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: AppColors.surface,
        border: Border.all(color: AppColors.line.withValues(alpha: 0.6)),
        borderRadius: BorderRadius.circular(AppRadius.lg),
        boxShadow: const [
          BoxShadow(
            color: Color(0x1417212F),
            blurRadius: 18,
            offset: Offset(0, 8),
          ),
        ],
      ),
      child: IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ColoredBox(
              color: statusColor,
              child: const SizedBox(width: 4),
            ),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.all(AppSpacing.space4),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Container(
                          width: 40,
                          height: 40,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: AppColors.blue.withValues(alpha: 0.12),
                            borderRadius: BorderRadius.circular(AppRadius.sm),
                          ),
                          child: const Icon(
                            Icons.handyman_rounded,
                            color: AppColors.blue,
                          ),
                        ),
                        const SizedBox(width: AppSpacing.space3),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                trade,
                                style: Theme.of(context).textTheme.labelLarge
                                    ?.copyWith(letterSpacing: -0.2),
                              ),
                              if(_requestDate(madeAt).isNotEmpty)
                                Text(
                                  _requestDate(madeAt),
                                  style: Theme.of(context).textTheme.bodyMedium
                                      ?.copyWith(
                                        color: AppColors.muted,
                                        height: 1.3,
                                        fontFeatures: const [
                                          FontFeature.tabularFigures(),
                                        ],
                                      ),
                                ),
                            ],
                          ),
                        ),
                        const SizedBox(width: AppSpacing.space2),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: AppSpacing.space2,
                            vertical: AppSpacing.space1,
                          ),
                          decoration: BoxDecoration(
                            color: statusFill,
                            border: Border.all(color: statusBorder),
                            borderRadius: BorderRadius.circular(AppRadius.sm),
                          ),
                          child: Text(
                            status,
                            style: Theme.of(context).textTheme.labelLarge
                                ?.copyWith(
                                  color: statusWord,
                                  letterSpacing: 0.2,
                                ),
                          ),
                        ),
                      ],
                    ),
                    for(final fact in facts) ...[
                      const SizedBox(height: AppSpacing.space3),
                      Text(fact.$1, style: captionStyle),
                      const SizedBox(height: AppSpacing.space1),
                      Text(fact.$2, style: valueStyle),
                    ],
                    ?photos,
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _InfoCard extends StatelessWidget {
  const _InfoCard({
    required this.title,
    required this.subtitle,
    required this.icon,
    this.highlighted = false,
    this.subtitleChild,
  });

  final String title;
  final String subtitle;
  final IconData icon;
  final bool highlighted;
  final Widget? subtitleChild;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(AppSpacing.space4),
      decoration: BoxDecoration(
        color: highlighted
            ? AppColors.soft
            : AppColors.surface.withValues(alpha: 0.88),
        border: Border.all(
          color: highlighted
              ? AppColors.red
              : AppColors.line.withValues(alpha: 0.6),
        ),
        borderRadius: BorderRadius.circular(AppRadius.md),
        boxShadow: const [
          BoxShadow(
            color: Color(0x1417212F),
            blurRadius: 18,
            offset: Offset(0, 8),
          ),
        ],
      ),
      child: Row(
        children: [
          Icon(icon, color: highlighted ? AppColors.red : AppColors.blue),
          const SizedBox(width: AppSpacing.space3),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: Theme.of(context).textTheme.labelLarge),
                const SizedBox(height: AppSpacing.space1),
                subtitleChild ??
                    Text(
                      subtitle,
                      style: Theme.of(context).textTheme.bodyMedium
                          ?.copyWith(color: AppColors.muted),
                    ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _SelectionChip extends StatelessWidget {
  const _SelectionChip({
    required this.label,
    required this.selected,
    required this.onPressed,
  });

  final String label;
  final bool selected;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return ChoiceChip(
      label: Text(label),
      selected: selected,
      onSelected: (_) {
        onPressed();
      },
      selectedColor: AppColors.blue,
      labelStyle: TextStyle(
        color: selected ? AppColors.surface : AppColors.ink,
        fontWeight: FontWeight.w700,
      ),
      side: BorderSide(color: selected ? AppColors.blue : AppColors.line),
    );
  }
}

LatLng _pointAlongRoute(List<LatLng> points, double fraction) {
  const distance = Distance(roundResult: false);
  final segments = <double>[];
  var total = 0.0;
  for(var i = 0; i < points.length - 1; i++) {
    final length = distance(points[i], points[i + 1]).toDouble();
    segments.add(length);
    total += length;
  }
  if(points.length == 1 || total == 0) {
    return points.first;
  }
  var target = fraction * total;
  for(var i = 0; i < segments.length; i++) {
    if(target <= segments[i] || i == segments.length - 1) {
      final t = segments[i] == 0 ? 0.0 : (target / segments[i]).clamp(0.0, 1.0);
      final a = points[i];
      final b = points[i + 1];
      return LatLng(
        a.latitude + ((b.latitude - a.latitude) * t),
        a.longitude + ((b.longitude - a.longitude) * t),
      );
    }
    target -= segments[i];
  }
  return points.last;
}

class _TripMap extends StatefulWidget {
  const _TripMap({super.key});

  @override
  State<_TripMap> createState() => _TripMapState();
}

class _TripMapState extends State<_TripMap> {
  final _mapController = MapController();
  bool _mapReady = false;

  @override
  void dispose() {
    _mapController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<EmergencyRequestState>();
    final fromLat = state.routeFromLat;
    final fromLng = state.routeFromLng;
    final toLat = state.routeToLat;
    final toLng = state.routeToLng;
    if(fromLat == null || fromLng == null || toLat == null || toLng == null) {
      _mapReady = false;
      final hereLat = state.driverAmbulanceLat;
      final hereLng = state.driverAmbulanceLng;
      if(hereLat != null && hereLng != null) {
        final here = LatLng(hereLat, hereLng);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(AppRadius.md),
              child: Container(
                height: 190,
                decoration: BoxDecoration(
                  border: Border.all(color: AppColors.line, width: 2),
                  borderRadius: BorderRadius.circular(AppRadius.md),
                ),
                child: FlutterMap(
                  options: MapOptions(initialCenter: here, initialZoom: 16),
                  children: [
                    TileLayer(
                      urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
                      userAgentPackageName: 'com.madadplus.madad_plus_mobile',
                      tileProvider: Platform.environment['FLUTTER_TEST'] == 'true'
                          ? _TestTileProvider()
                          : NetworkTileProvider(),
                    ),
                    MarkerLayer(
                      markers: [
                        Marker(
                          point: here,
                          width: 41,
                          height: 41,
                          child: Image.asset(
                            'assets/ambulance.png',
                            width: 41,
                            height: 41,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
            if(state.routeError != null) ...[
              const SizedBox(height: AppSpacing.space3),
              _ErrorNotice(message: state.routeError!),
            ],
          ],
        );
      }
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            height: 190,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: AppColors.page,
              borderRadius: BorderRadius.circular(AppRadius.md),
              border: Border.all(color: AppColors.line, width: 2),
            ),
            child: const Icon(
              Icons.location_on_rounded,
              color: AppColors.blue,
              size: 42,
            ),
          ),
          if(state.routeError != null) ...[
            const SizedBox(height: AppSpacing.space3),
            _ErrorNotice(message: state.routeError!),
          ],
        ],
      );
    }

    final start = LatLng(fromLat, fromLng);
    final destination = LatLng(toLat, toLng);
    final points = state.routePoints ?? [start, destination];
    final ambulance = _pointAlongRoute(points, state.routeProgress());
    if(_mapReady) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if(mounted && _mapReady) {
          _mapController.move(ambulance, 15);
        }
      });
    }

    return ClipRRect(
      borderRadius: BorderRadius.circular(AppRadius.md),
      child: Container(
        height: 190,
        decoration: BoxDecoration(
          border: Border.all(color: AppColors.line, width: 2),
          borderRadius: BorderRadius.circular(AppRadius.md),
        ),
        child: FlutterMap(
          mapController: _mapController,
          options: MapOptions(
            initialCenter: ambulance,
            initialZoom: 15,
            onMapReady: () {
              _mapReady = true;
            },
          ),
          children: [
            TileLayer(
              urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
              userAgentPackageName: 'com.madadplus.madad_plus_mobile',
              tileProvider: Platform.environment['FLUTTER_TEST'] == 'true'
                  ? _TestTileProvider()
                  : NetworkTileProvider(),
            ),
            PolylineLayer(
              polylines: [
                Polyline(
                  points: points,
                  strokeWidth: 4,
                  color: AppColors.blue,
                ),
              ],
            ),
            MarkerLayer(
              markers: [
                Marker(
                  point: ambulance,
                  width: 41,
                  height: 41,
                  child: Image.asset(
                    'assets/ambulance.png',
                    width: 41,
                    height: 41,
                  ),
                ),
                Marker(
                  point: destination,
                  width: 36,
                  height: 36,
                  child: const Icon(
                    Icons.location_on,
                    color: AppColors.blue,
                    size: 36,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _StatusPill extends StatelessWidget {
  const _StatusPill({required this.label, required this.color});

  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: Alignment.centerLeft,
      child: Container(
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.space3,
          vertical: AppSpacing.space2,
        ),
        decoration: BoxDecoration(
          color: color,
          borderRadius: BorderRadius.circular(99),
        ),
        child: Text(
          label,
          style: Theme.of(context).textTheme.labelSmall
              ?.copyWith(color: AppColors.surface),
        ),
      ),
    );
  }
}

class _DemoNotice extends StatelessWidget {
  const _DemoNotice();

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(AppSpacing.space3),
      decoration: BoxDecoration(
        border: Border.all(color: AppColors.red),
        borderRadius: BorderRadius.circular(AppRadius.sm),
      ),
      child: Text(
        'This is a simulation. In a real emergency, call 1122.',
        style: Theme.of(context).textTheme.bodyMedium
            ?.copyWith(color: AppColors.red, fontWeight: FontWeight.w700),
      ),
    );
  }
}

class _ErrorNotice extends StatelessWidget {
  const _ErrorNotice({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(AppSpacing.space3),
      decoration: BoxDecoration(
        color: AppColors.surface,
        border: Border.all(color: AppColors.red),
        borderRadius: BorderRadius.circular(AppRadius.sm),
      ),
      child: Text(
        message,
        style: Theme.of(context).textTheme.bodyMedium
            ?.copyWith(color: AppColors.red, fontWeight: FontWeight.w700),
      ),
    );
  }
}

class _OtpBox extends StatelessWidget {
  const _OtpBox();

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 56,
      height: 56,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(14),
        boxShadow: const [
          BoxShadow(
            color: Color(0x1417212F),
            blurRadius: 12,
            offset: Offset(0, 4),
          ),
        ],
      ),
      child: Text('•', style: Theme.of(context).textTheme.headlineSmall),
    );
  }
}

class _MarkPlate extends StatelessWidget {
  const _MarkPlate({
    required this.icon,
    required this.color,
    this.alignment = Alignment.centerLeft,
  });

  final IconData icon;
  final Color color;
  final Alignment alignment;

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: alignment,
      child: Container(
        width: 88,
        height: 88,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(28),
        ),
        child: Icon(icon, color: color, size: 44),
      ),
    );
  }
}

class _SoftArrive extends StatefulWidget {
  const _SoftArrive({required this.child});

  final Widget child;

  @override
  State<_SoftArrive> createState() => _SoftArriveState();
}

class _SoftArriveState extends State<_SoftArrive>
    with SingleTickerProviderStateMixin {
  late final AnimationController motion;

  @override
  void initState() {
    super.initState();
    motion = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 280),
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if(!mounted) {
        return;
      }
      if(MediaQuery.disableAnimationsOf(context)) {
        motion.duration = const Duration(milliseconds: 200);
      }
      motion.forward();
    });
  }

  @override
  void dispose() {
    motion.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    return AnimatedBuilder(
      animation: motion,
      builder: (context, child) {
        final t = Curves.easeOutCubic.transform(motion.value);
        return Opacity(
          opacity: t,
          child: Transform.translate(
            offset: Offset(0, reduceMotion ? 0 : (1 - t) * 8),
            child: child,
          ),
        );
      },
      child: widget.child,
    );
  }
}

class _PressScale extends StatefulWidget {
  const _PressScale({required this.child});

  final Widget child;

  @override
  State<_PressScale> createState() => _PressScaleState();
}

class _PressScaleState extends State<_PressScale>
    with SingleTickerProviderStateMixin {
  late final AnimationController press = AnimationController.unbounded(
    vsync: this,
  );

  void settle(double target) {
    press.animateWith(
      SpringSimulation(_pressSpring, press.value, target, press.velocity),
    );
  }

  @override
  void dispose() {
    press.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if(context.findAncestorStateOfType<_PressScaleState>() != null) {
      return widget.child;
    }
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    return Listener(
      onPointerDown: (_) {
        settle(1);
      },
      onPointerUp: (_) {
        settle(0);
      },
      onPointerCancel: (_) {
        settle(0);
      },
      child: AnimatedBuilder(
        animation: press,
        builder: (context, child) {
          final pressed = press.value.clamp(0.0, 1.0);
          if(reduceMotion) {
            return Opacity(opacity: 1 - (0.2 * pressed), child: child);
          }
          return Transform.scale(scale: 1 - (0.03 * pressed), child: child);
        },
        child: widget.child,
      ),
    );
  }
}

class _GroupedLink {
  const _GroupedLink(this.label, this.onPressed);

  final String label;
  final VoidCallback onPressed;
}

class _GroupedLinks extends StatelessWidget {
  const _GroupedLinks({required this.links});

  final List<_GroupedLink> links;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: AppColors.surface,
      borderRadius: BorderRadius.circular(14),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          for(var index = 0; index < links.length; index++) ...[
            _PressScale(
              child: SizedBox(
                width: double.infinity,
                child: TextButton(
                  onPressed: links[index].onPressed,
                  child: Text(links[index].label),
                ),
              ),
            ),
            if(index != links.length - 1)
              const Divider(height: 1, thickness: 1, color: AppColors.line),
          ],
        ],
      ),
    );
  }
}

class _InsetGroup extends StatelessWidget {
  const _InsetGroup({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: AppColors.surface,
      borderRadius: BorderRadius.circular(14),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for(var index = 0; index < children.length; index++) ...[
            children[index],
            if(index != children.length - 1)
              const Divider(height: 1, thickness: 1, color: AppColors.line),
          ],
        ],
      ),
    );
  }
}

class _InsetRow extends StatelessWidget {
  const _InsetRow({
    required this.label,
    required this.onPressed,
    this.note,
    this.dateLabel,
    this.status,
    this.statusColor,
    this.showChevron = true,
    this.count,
  });

  final String label;
  final int? count;
  final String? note;
  final String? dateLabel;
  final String? status;
  final Color? statusColor;
  final VoidCallback onPressed;
  final bool showChevron;

  @override
  Widget build(BuildContext context) {
    final style = Theme.of(context).textTheme.labelLarge?.copyWith(
      color: showChevron ? AppColors.ink : AppColors.blue,
      fontWeight: FontWeight.w600,
      height: 1.3,
    );
    final detail = note;
    final hasNote = detail != null && detail.isNotEmpty;
    final hasStatus = status != null && status!.isNotEmpty;
    final noteStyle = style?.copyWith(fontWeight: FontWeight.w400, height: 1.5);
    final Widget text;
    if(hasStatus) {
      text = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Expanded(child: Text(label, style: style)),
              const SizedBox(width: AppSpacing.space3),
              _JobStatusBox(label: status!, color: statusColor ?? AppColors.green),
              if(showChevron) ...[
                const SizedBox(width: AppSpacing.space2),
                const Icon(
                  Icons.chevron_right_rounded,
                  color: AppColors.muted,
                  size: 22,
                ),
              ],
            ],
          ),
          if(dateLabel != null && dateLabel!.isNotEmpty) ...[
            const SizedBox(height: AppSpacing.space2),
            Text(dateLabel!, style: noteStyle),
          ],
          if(hasNote) ...[
            const SizedBox(height: AppSpacing.space2),
            Text(detail!, style: noteStyle),
          ],
        ],
      );
    }
    else if(!hasNote) {
      text = Text(label, style: style);
    }
    else {
      text = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(label, style: style),
          const SizedBox(height: AppSpacing.space2),
          Text(detail!, style: noteStyle),
        ],
      );
    }
    final Widget row;
    if(!showChevron) {
      row = Center(child: text);
    }
    else if(hasStatus) {
      row = text;
    }
    else {
      row = Row(
        children: [
          Expanded(child: text),
          if(count != null) ...[
            _CountCircle(count: count!),
            const SizedBox(width: AppSpacing.space2),
          ],
          const Icon(
            Icons.chevron_right_rounded,
            color: AppColors.muted,
            size: 22,
          ),
        ],
      );
    }
    return InkWell(
      onTap: onPressed,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 52),
        child: Padding(
          padding: EdgeInsets.symmetric(
            horizontal: AppSpacing.space4,
            vertical: hasStatus ? AppSpacing.space3 : 0,
          ),
          child: row,
        ),
      ),
    );
  }
}

class _CountCircle extends StatelessWidget {
  const _CountCircle({required this.count});

  final int count;

  @override
  Widget build(BuildContext context) {
    return Container(
      constraints: const BoxConstraints(minWidth: 26, minHeight: 26),
      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.space2),
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: count == 0 ? AppColors.muted : AppColors.blue,
        borderRadius: BorderRadius.circular(13),
      ),
      child: Text(
        '$count',
        style: Theme.of(context).textTheme.labelSmall?.copyWith(
          color: AppColors.surface,
          fontWeight: FontWeight.w700,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      ),
    );
  }
}

class _JobStatusBox extends StatelessWidget {
  const _JobStatusBox({required this.label, required this.color});

  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final yellowish = color == AppColors.orange;
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.space2,
        vertical: AppSpacing.space1,
      ),
      decoration: BoxDecoration(
        color: yellowish ? const Color(0xFFFFF4D6) : color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: color.withValues(alpha: 0.35)),
      ),
      child: Text(
        label,
        style: Theme.of(context).textTheme.labelSmall?.copyWith(
          color: color,
          fontWeight: FontWeight.w600,
          letterSpacing: 0.2,
          height: 1.2,
        ),
      ),
    );
  }
}



