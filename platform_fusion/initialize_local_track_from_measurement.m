%measurement：当前这一条原始量测，已经被转换成 0708 的统一格式；
%sensorConfig：传感器配置，里面有传感器位置、地球半径、参考经纬度等；
%state：输出的六维初始状态；
%covariance：输出的六维协方差；
%kinematicCapable：量测能不能独立初始化航迹标志位。
% 用原生量测建立局部航迹先验；大范围不确定度进入P而不是量测R。
%融合中心后面的初始融合航迹如果一开始离真值很远，很多时候不是 MDA 关联本身造成的，而是这里给局部航迹的初值本来就不准。

function [state, covariance, kinematicCapable] = ...
    initialize_local_track_from_measurement(measurement, sensorConfig)
%初始化默认值：
sensorPosition = sensorConfig.positionMeter(:, measurement.sensorId);
state = zeros(6, 1);
covariance = eye(6) * 1e12;%covariance 先设成极大值，不确定。
%[x, y, z, vx, vy, vz]
switch measurement.kind
    %雷达四维量测：距离 range 方位 azimuth 俯仰 elevation 径向速度 range-rate
    case 'radar4d'
        rangeValue = measurement.z(1);
        azimuth = measurement.z(2);
        elevation = measurement.z(3);%取出距离、方位角、俯仰角。
        lineOfSight = [cos(elevation) * sin(azimuth); ...
                       cos(elevation) * cos(azimuth); sin(elevation)];
        state(1:3) = sensorPosition + rangeValue * lineOfSight;
        state(4:6) = measurement.z(4) * lineOfSight;
        [~, positionCovariance] = spherical_to_cartesian_cov_simple( ...
            rangeValue, azimuth, elevation, sqrt(measurement.R(1, 1)), ...
            sqrt(measurement.R(2, 2)), sqrt(measurement.R(3, 3)));
        velocitySigma = sensor_config_value(sensorConfig, ...
            'radarInitialVelocitySigma', 180);
        covariance = blkdiag(positionCovariance, ...
            eye(3) * velocitySigma^2);%协方差由两部分组成：速度不确定
        kinematicCapable = true;

    case 'bearing2d'
        % 单站纯方位/俯仰不能独立确定距离和速度，不构造伪初始状态。
        kinematicCapable = false;

    case 'azimuth1d'
        % 单站单方位不具备可靠六维可观测性，不构造伪初始状态。
        kinematicCapable = false;

    case 'range_azimuth2d'
        % 距离+方位缺少俯仰/高度和速度，不构造伪初始状态。IFF 当前转换后的类型：距离 + 方位
        kinematicCapable = false;

    case 'range_az_el3d'
        % TCAS 距离+方位+俯仰可以给出三维位置；速度不可直接观测，
        % 因此用零速度初始化并给速度较大的不确定度。
        rangeValue = measurement.z(1);
        azimuth = measurement.z(2);
        elevation = measurement.z(3);
        lineOfSight = [cos(elevation) * sin(azimuth); ...
                       cos(elevation) * cos(azimuth); sin(elevation)];
        state(1:3) = sensorPosition + rangeValue * lineOfSight;
        state(4:6) = zeros(3, 1);
        [~, positionCovariance] = spherical_to_cartesian_cov_simple( ...
            rangeValue, azimuth, elevation, sqrt(measurement.R(1, 1)), ...
            sqrt(measurement.R(2, 2)), sqrt(measurement.R(3, 3)));
        velocitySigma = sensor_config_value(sensorConfig, ...
            'tcasInitialVelocitySigma', 220);
        covariance = blkdiag(positionCovariance, ...
            eye(3) * velocitySigma^2);% 因此用零速度初始化并给速度较大的不确定度。
        kinematicCapable = true;

    case 'position3d'
        % ADI等三维位置报告能够初始化位置，但速度必须由后续多帧位置估计。
        state(1:3) = measurement.z(1:3);
        state(4:6) = zeros(3, 1);
        velocitySigma = sensor_config_value(sensorConfig, ...
            'positionInitialVelocitySigma', 300);
        positionCovariance = measurement.R(1:3, 1:3);
        covariance = blkdiag(positionCovariance, ...
            eye(3) * velocitySigma^2);
        kinematicCapable = true;

    case 'geodetic3d'
        earthRadius = sensorConfig.earthRadiusMeter;
        latitude0 = sensorConfig.referenceLatitudeRad;
        longitude0 = sensorConfig.referenceLongitudeRad;
        altitude0 = sensorConfig.referenceAltitudeMeter;
        latitude = measurement.z(1);
        longitude = measurement.z(2);
        altitude = measurement.z(3);
        state(1:3) = [(longitude - longitude0) * earthRadius * cos(latitude0); ...
                      (latitude - latitude0) * earthRadius; ...
                      altitude - altitude0];
        geodeticToEnuJacobian = [0, earthRadius * cos(latitude0), 0; ...
                                 earthRadius, 0, 0; ...
                                 0, 0, 1];
        positionCovariance = geodeticToEnuJacobian * measurement.R * ...
            geodeticToEnuJacobian';
        covariance = blkdiag(positionCovariance, eye(3) * 150^2);
        kinematicCapable = true;

    case 'state6d'
        %当前 ADS-B 在主流程里通常会被转成 state6d：
        state = measurement.z;
        covariance = measurement.R;
        kinematicCapable = true;

    otherwise
        % 未支持的属性量测不包含运动状态。
        state = zeros(6, 1);
        covariance = eye(6) * 1e12;
        kinematicCapable = false;
end
covariance = (covariance + covariance') / 2 + eye(6) * 1e-6;
end

function value = sensor_config_value(sensorConfig, fieldName, defaultValue)
if isstruct(sensorConfig) && isfield(sensorConfig, fieldName) && ...
        isfinite(sensorConfig.(fieldName)) && sensorConfig.(fieldName) > 0
    value = sensorConfig.(fieldName);
else
    value = defaultValue;
end
end
