import 'package:app_links/app_links.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:crm_mobile/blocs/login_bloc.dart';
import 'package:crm_mobile/blocs/login_event.dart';
import 'package:crm_mobile/core/services/oauth_service.dart';
import 'package:crm_mobile/core/services/secure_token_storage.dart';
import 'package:crm_mobile/repositories/login_repository.dart';
import 'package:crm_mobile/screens/auth/login_screen.dart';
import 'package:crm_mobile/usecases/login_usecase.dart';

class NoScreenLinks extends Fake implements AppLinks {
  @override
  Stream<Uri> get uriLinkStream => const Stream.empty();
  @override
  Future<Uri?> getInitialLink() async => null;
}

class ScreenRepository extends Fake implements LoginRepository {}

class ScreenOAuth extends OAuthService {
  ScreenOAuth(SecureTokenStorage storage, SharedPreferences prefs)
    : super(
        tokenStorage: storage,
        sharedPreferences: prefs,
        appLinks: NoScreenLinks(),
      );
  int launches = 0;
  @override
  Future<bool> startAuthorizationFlow({String? emailHint}) async {
    launches++;
    return true;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late SharedPreferences prefs;
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
  });
  testWidgets('login opens only after Sign In and displays failures once', (
    tester,
  ) async {
    final storage = SecureTokenStorage(sharedPreferences: prefs);
    final oauth = ScreenOAuth(storage, prefs);
    final bloc = LoginBloc(
      loginUseCase: LoginUseCase(ScreenRepository()),
      oauthService: oauth,
    );
    await tester.pumpWidget(
      MaterialApp(
        home: BlocProvider.value(value: bloc, child: const LoginScreenView()),
      ),
    );
    await tester.pump();
    expect(oauth.launches, 0);
    await tester.tap(find.text('Sign In with Tickora'));
    await tester.pump();
    expect(oauth.launches, 1);
    bloc.add(const LoginOAuthFailed('Please try again.'));
    await tester.pump();
    await tester.pump();
    expect(find.text('Please try again.'), findsOneWidget);
    expect(find.byType(SnackBar), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.runAsync(() => bloc.close());
    oauth.dispose();
  });
}
