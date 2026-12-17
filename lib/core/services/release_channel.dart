// Empty for regular builds. Example Beta value: 1.4.5-beta.2
const betaVersion = String.fromEnvironment('PROJECTOR_GRID_BETA');
const isBeta = betaVersion != '';
const appName = isBeta ? 'Projector Control Beta' : 'Projector Control';
const appVersion = isBeta
    ? betaVersion
    : String.fromEnvironment('FLUTTER_BUILD_NAME');
const appTitle = appVersion == '' ? appName : '$appName $appVersion';
