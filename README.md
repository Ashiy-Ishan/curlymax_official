# CURLYmax

**Learn • Build • Discover • Have Fun**

![Flutter](https://img.shields.io/badge/Flutter-02569B?logo=flutter&logoColor=white)
![Dart](https://img.shields.io/badge/Dart-0175C2?logo=dart&logoColor=white)
![Supabase](https://img.shields.io/badge/Supabase-3FCF8E?logo=supabase&logoColor=white)
![Android](https://img.shields.io/badge/Android-3DDC84?logo=android&logoColor=white)
![Firebase](https://img.shields.io/badge/Firebase-FFCA28?logo=firebase&logoColor=black)
![Version](https://img.shields.io/badge/Version-1.1.0-blue)

## About CURLYmax

CURLYmax is an Android learning platform designed for anyone interested in technology, programming, and computer science.

Built with Flutter and powered by Supabase, the application brings educational videos, interactive quizzes, personal notes, and learning progress together in one place.

All learning content is delivered directly from the live backend, allowing new content to be published without releasing a new application update.

## Features

- **Video Learning** — Explore educational videos and organized learning content.
- **Interactive Quizzes** — Test your knowledge with server-side answer evaluation.
- **Personal Notes** — Save and manage your learning notes.
- **Learning Progress** — Keep track of your quiz scores.
- **Authentication** — Secure account management with Google Sign-In support.
- **Real-time Updates** — Access newly published content without updating the app.
- **Push Notifications** — Receive updates through Firebase Cloud Messaging when enabled.
- **Offline Support** — View previously cached catalog content.
- **Guest Access** — Browse publicly available learning content without an account.
- **Dynamic Content Management** — Publish videos, quizzes, and new learning sections through the backend.

## Technology Stack

| Technology | Purpose |
|---|---|
| Flutter | Mobile application development |
| Dart | Application programming language |
| Supabase | Backend services |
| PostgreSQL | Database management |
| Supabase Auth | User authentication |
| Supabase Realtime | Real-time content updates |
| Firebase Cloud Messaging | Push notifications |
| YouTube | Educational video content |
| Python | Build, configuration and testing utilities |
| GitHub Actions | Continuous integration |

## Application Information

| Property | Details |
|---|---|
| Application | CURLYmax |
| Platform | Android |
| Package Name | `com.curlymax.app` |
| Version | `1.1.0+2` |
| Minimum Android API | 24 |
| Target Android API | 37 |
| Flutter | 3.47.9 |
| Dart | 3.13.7 |
| Java Development Kit | JDK 25 |

## Getting Started

### 1. Prerequisites

Make sure the following tools are installed:

- Flutter SDK
- Dart SDK
- Android Studio
- Android SDK
- JDK 25
- Python 3
- Git

### 2. Configure Supabase

Create a local configuration file using the provided example:

```bash
cp config/live.example.json config/live.json
```

Update `config/live.json` with your Supabase project URL and public publishable or anonymous key.

The configuration file is excluded from version control.

Never include database passwords, service-role keys, secret keys, or private credentials in the mobile application.

### 3. Install Dependencies

```bash
flutter pub get
```

### 4. Run the Application

Connect an Android device or start an emulator, then run:

```bash
flutter run --dart-define-from-file=config/live.json
```

## Build and Install

Build the Android APK using the included build script:

```bash
python3 scripts/build_android.py
```

The generated APK will be available at:

```text
artifacts/CURLYmax-live.apk
```

Install the APK on a connected Android device:

```bash
adb install -r artifacts/CURLYmax-live.apk
```

The generated APK is debug-signed and intended for development and testing. Google Play production releases require separate release-signing configuration.

## Backend Setup

CURLYmax uses Supabase as its primary backend.

For a new Supabase project:

1. Open the Supabase Dashboard.
2. Navigate to the SQL Editor.
3. Open the `supabase/install.sql` file.
4. Execute the SQL script.
5. Configure the application with your project credentials.

The installation configures:

- Database migrations
- Row Level Security (RLS)
- Server-side quiz evaluation
- Content publication infrastructure
- Initial CURLYmax channel and learning section

Existing projects can apply the versioned migrations through the Supabase CLI.

The application does not include sample videos, demo accounts, or predefined quizzes. Content becomes available after it is published to the backend.

For more information, see the [Setup and Publishing Guide](docs/SETUP.md).

## Firebase Notifications

Firebase Cloud Messaging provides push notification support.

To enable notifications:

1. Create a Firebase project.
2. Register an Android application using `com.curlymax.app`.
3. Download the `google-services.json` configuration file.
4. Save it inside the `config/` directory.
5. Run the Firebase configuration script:

```bash
python3 scripts/configure_firebase.py
```

6. Configure the server-side notification sender and scheduled job.
7. Rebuild the application.

Firebase is optional. Videos, authentication, notes, and quizzes continue to work through Supabase when notifications are disabled.

Read the [Firebase Configuration Guide](docs/SETUP.md#firebase-notifications) for more details.

## Testing and Quality Assurance

CURLYmax includes automated checks for application functionality, backend communication, configuration validation, and security.

### Flutter Analysis

```bash
flutter analyze
```

### Automated Tests

```bash
flutter test
```

### Live Backend Verification

```bash
python3 scripts/check_live_backend.py
```

These checks cover:

- API communication
- Authentication and access control
- Server-side quiz evaluation
- Configuration validation
- Offline catalog behavior
- Guest access permissions
- Application UI states

### Android Integration Testing

Start the local Supabase environment and an ARM64 Android emulator.

```bash
supabase start
python3 scripts/run_live_android_test.py emulator-5554
```

Integration tests use temporary accounts and isolated learning content. Test data is automatically removed afterward.

The integration test runner is restricted to the local Supabase environment on port 55321 and does not modify the hosted production backend.

### Additional Backend Checks

```bash
python3 scripts/verify_backend.py
node scripts/verify_realtime.mjs
```

The Realtime verification script requires Node.js 22 or later.

See the [Verification Report](docs/VERIFICATION.md) for completed checks and outstanding acceptance testing.

## Security and Privacy

Security is an important part of the CURLYmax architecture.

- User authentication is managed through Supabase Auth.
- Database access is protected using Row Level Security.
- Quiz answers are evaluated on the server.
- Private credentials are excluded from client configuration.
- Guest users have restricted access to private information.
- Integration testing is isolated from production data.
- Google OAuth secrets and Firebase service-account credentials are stored securely on the server or in the relevant service consoles.

## Application Branding

CURLYmax uses its signature dark-and-lime C/play logo across the application.

The branding includes:

- Android launcher icon
- Adaptive application icon
- Startup screen icon
- Themed monochrome icon

The main adaptive icon foreground is located at:

```text
android/app/src/main/res/drawable/ic_curlymax_foreground.xml
```

Refer to the [App Icon Guide](docs/SETUP.md#app-icon) before modifying application branding.

## Documentation

| Documentation | Description |
|---|---|
| [Setup Guide](docs/SETUP.md) | Application and backend configuration |
| [Publishing Guide](docs/SETUP.md) | Publishing videos, quizzes and learning content |
| [Firebase Setup](docs/SETUP.md#firebase-notifications) | Push notification configuration |
| [App Branding](docs/SETUP.md#app-icon) | Application icons and branding |
| [Verification Report](docs/VERIFICATION.md) | Testing results and verification status |

## Developer

**Ashinshana Ishan**

Developer and creator of CURLYmax.

- [GitHub](https://github.com/Ashiy-Ishan)
- [YouTube](https://www.youtube.com/@ashiy_ish)

## Support the Project

If you find CURLYmax useful, consider giving this repository a star, sharing the application, or providing feedback.

Your support helps improve the platform and create more educational content.

---

**CURLYmax | OFFICIAL**

Learn something new. Build something great. Keep discovering.
