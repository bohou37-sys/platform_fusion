function [predictedMeasurement, H] = native_measurement_model( ...
    state, measurementKind, sensorPosition, sensorConfig)
% 六维状态到各传感器原生量测空间的非线性模型及雅可比。
position = state(1:3) - sensorPosition;
velocity = state(4:6);
east = position(1); north = position(2); up = position(3);
horizontalSquare = max(east^2 + north^2, 1);
horizontalRange = sqrt(horizontalSquare);
rangeSquare = max(horizontalSquare + up^2, 1);
rangeValue = sqrt(rangeSquare);

rangeRow = [position' / rangeValue, zeros(1, 3)];
azimuthRow = [north / horizontalSquare, -east / horizontalSquare, 0, 0, 0, 0];
elevationRow = [-up * east / (horizontalRange * rangeSquare), ...
                -up * north / (horizontalRange * rangeSquare), ...
                 horizontalRange / rangeSquare, 0, 0, 0];
radialVelocity = position' * velocity / rangeValue;
radialPositionDerivative = velocity / rangeValue - ...
    radialVelocity * position / rangeSquare;
radialVelocityRow = [radialPositionDerivative', position' / rangeValue];

switch measurementKind
    case 'radar4d'
        predictedMeasurement = [rangeValue; atan2(east, north); ...
            atan2(up, horizontalRange); radialVelocity];
        H = [rangeRow; azimuthRow; elevationRow; radialVelocityRow];
    case 'range_az_el3d'
        predictedMeasurement = [rangeValue; atan2(east, north); ...
            atan2(up, horizontalRange)];
        H = [rangeRow; azimuthRow; elevationRow];
    case 'bearing2d'
        predictedMeasurement = [atan2(east, north); atan2(up, horizontalRange)];
        H = [azimuthRow; elevationRow];
    case 'azimuth1d'
        predictedMeasurement = atan2(east, north);
        H = azimuthRow;
    case 'range_azimuth2d'
        predictedMeasurement = [rangeValue; atan2(east, north)];
        H = [rangeRow; azimuthRow];
    case 'position3d'
        predictedMeasurement = state(1:3);
        H = [eye(3), zeros(3)];
    case 'geodetic3d'
        earthRadius = sensorConfig.earthRadiusMeter;
        latitude0 = sensorConfig.referenceLatitudeRad;
        longitude0 = sensorConfig.referenceLongitudeRad;
        altitude0 = sensorConfig.referenceAltitudeMeter;
        predictedMeasurement = [latitude0 + state(2) / earthRadius; ...
            longitude0 + state(1) / (earthRadius * cos(latitude0)); ...
            altitude0 + state(3)];
        H = [0, 1 / earthRadius, 0, 0, 0, 0; ...
             1 / (earthRadius * cos(latitude0)), 0, 0, 0, 0, 0; ...
             0, 0, 1, 0, 0, 0];
    case 'state6d'
        predictedMeasurement = state;
        H = eye(6);
    otherwise
        predictedMeasurement = zeros(0, 1);
        H = zeros(0, 6);
end
end
