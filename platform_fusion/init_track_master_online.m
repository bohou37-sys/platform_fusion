function session = init_track_master_online(simConfig, options)
%INIT_TRACK_MASTER_ONLINE 初始化一个独立的在线融合会话。
if nargin < 1 || isempty(simConfig)
    error('init_track_master_online:MissingConfig', ...
        'simConfig is required.');
end
if nargin < 2 || isempty(options)
    options = struct();
end

refLlaDeg = option_value(options, 'refLlaDeg', simConfig.ref_lla);
sensorNumber = 6;
fusionConfig = build_fusion_config(options);
sensorConfig = build_sensor_config(refLlaDeg, options);

session = struct();
session.version = '0713-online';
session.refLlaDeg = refLlaDeg(:)';
session.simConfig = simConfig;
session.sensorConfig = sensorConfig;
session.fusionConfig = fusionConfig;
session.associationMethod = option_value(options, ...
    'associationMethod', 4);
session.updateMethod = option_value(options, 'updateMethod', 2);
session.trackBank = repmat(fusion_track_template(sensorNumber, ...
    fusionConfig.windowLength), 0, 1);
session.nextTrackId = 1;
session.lowDimMeasurementCache = repmat(native_measurement_template(), 0, 1);
session.lastTime = -inf;
session.frameCount = 0;
session.sensorNumber = sensorNumber;
session.sensorNames = {'radar', 'eoir', 'esm', 'iff', 'tcas', 'adsb'};
session.storeHistory = option_value(options, 'storeHistory', true);
session.convertedCountBySensor = zeros(1, sensorNumber);
session.associationCountBySensor = zeros(1, sensorNumber);
session.missCountBySensor = zeros(1, sensorNumber);
session.skippedMeasurementCount = 0;
session.frameRuntimeSecond = zeros(1, 0);
session.trackCount = zeros(1, 0);
session.confirmedTrackCount = zeros(1, 0);
session.trackHistory = cell(1, 0);
session.frameDiagnostics = cell(1, 0);
end

function sensorConfig = build_sensor_config(refLlaDeg, options)
sensorConfig = struct();
sensorConfig.name = {'track-master radar', 'track-master EOIR', ...
    'track-master ESM', 'track-master IFF', ...
    'track-master TCAS', 'track-master ADS-B'};
sensorConfig.referenceLatitudeRad = refLlaDeg(1) * pi / 180;
sensorConfig.referenceLongitudeRad = refLlaDeg(2) * pi / 180;
sensorConfig.referenceAltitudeMeter = refLlaDeg(3);
sensorConfig.positionMeter = zeros(3, 6);
sensorConfig.earthRadiusMeter = 6378137;
sensorConfig.bearingInitialRangeMeter = 40e3;
sensorConfig.bearingInitialRangeSigmaMeter = 20e3;
sensorConfig.bearingInitialAltitudeMeter = 10e3;
sensorConfig.radarInitialVelocitySigma = option_value(options, ...
    'radarInitialVelocitySigma', 180);
sensorConfig.tcasInitialVelocitySigma = option_value(options, ...
    'tcasInitialVelocitySigma', 220);
sensorConfig.positionInitialVelocitySigma = option_value(options, ...
    'positionInitialVelocitySigma', 300);
end

function config = build_fusion_config(options)
config.gateThreshold = option_value(options, 'gateThreshold', 25);
config.typeWeight = option_value(options, 'typeWeight', 1.0);
config.sideWeight = option_value(options, 'sideWeight', 0.7);
config.rcsWeight = option_value(options, 'rcsWeight', 0.25);
config.motionWeight = option_value(options, 'motionWeight', 0.5);
config.qualityWeight = option_value(options, 'qualityWeight', 0.3);
config.missPenalty = option_value(options, 'missPenalty', 250);
config.mdaMissingSensorPenalty = option_value(options, ...
    'mdaMissingSensorPenalty', []);
config.mdaTupleGateThreshold = option_value(options, ...
    'mdaTupleGateThreshold', []);
config.mdaExactClusterMaximumTarget = option_value(options, ...
    'mdaExactClusterMaximumTarget', 8);
config.mdaMaxCandidatePerSensor = option_value(options, ...
    'mdaMaxCandidatePerSensor', 3);
config.mdaMaxTuplePerTarget = option_value(options, ...
    'mdaMaxTuplePerTarget', 80);
config.switchPenalty = option_value(options, 'switchPenalty', 8);
config.windowLength = option_value(options, 'windowLength', 5);
config.maximumMiss = option_value(options, 'maximumMiss', 30);
config.initiationGateThreshold = option_value(options, ...
    'initiationGateThreshold', 16.3);
config.secondaryGateThreshold = option_value(options, ...
    'secondaryGateThreshold', 100);
config.identifierAssociationMaximumDistance = option_value(options, ...
    'identifierAssociationMaximumDistance', 20e3);
config.identifierMergeMaximumDistance = option_value(options, ...
    'identifierMergeMaximumDistance', 1e3);
config.identifierMergeMinimumCommonSource = option_value(options, ...
    'identifierMergeMinimumCommonSource', 2);
config.confirmationHitCount = option_value(options, ...
    'confirmationHitCount', 3);
config.confirmationKinematicHitCount = option_value(options, ...
    'confirmationKinematicHitCount', config.confirmationHitCount);
config.confirmationMinimumDurationSecond = option_value(options, ...
    'confirmationMinimumDurationSecond', 2.0);
config.kinematicConfirmationMaximumGapSecond = option_value(options, ...
    'kinematicConfirmationMaximumGapSecond', 1.5);
config.maximumInitialSpeedMeterPerSecond = option_value(options, ...
    'maximumInitialSpeedMeterPerSecond', 1500);
config.initialVelocityBlend = option_value(options, ...
    'initialVelocityBlend', 0.7);
config.mdaKinematicOnly = option_value(options, ...
    'mdaKinematicOnly', true);
config.lowDimCacheEnabled = option_value(options, ...
    'lowDimCacheEnabled', true);
config.lowDimCacheMaximumAgeSecond = option_value(options, ...
    'lowDimCacheMaximumAgeSecond', 2.0);
config.lowDimCacheAgeScaleSecond = option_value(options, ...
    'lowDimCacheAgeScaleSecond', 1.0);
config.lowDimCacheMaximumCount = option_value(options, ...
    'lowDimCacheMaximumCount', 200);
config.processNoisePositionSigma = option_value(options, ...
    'processNoisePositionSigma', [20, 20, 10]);
config.processNoiseVelocitySigma = option_value(options, ...
    'processNoiseVelocitySigma', [3, 3, 2]);
config.associationRadarRangeRateSigmaFloor = option_value(options, ...
    'associationRadarRangeRateSigmaFloor', 0);
config.radarRangeRateSigmaFloor = option_value(options, ...
    'radarRangeRateSigmaFloor', 0);
end

function value = option_value(options, fieldName, defaultValue)
if isstruct(options) && isfield(options, fieldName) && ...
        ~isempty(options.(fieldName))
    value = options.(fieldName);
else
    value = defaultValue;
end
end
