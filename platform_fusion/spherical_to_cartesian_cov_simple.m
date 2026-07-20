function [position, positionCovariance] = ...
    spherical_to_cartesian_cov_simple(rangeValue, azimuth, elevation, ...
    sigmaRange, sigmaAzimuth, sigmaElevation)
% ENU球坐标转换为ENU直角坐标，并用雅可比矩阵传播协方差。

east = rangeValue * cos(elevation) * sin(azimuth);
north = rangeValue * cos(elevation) * cos(azimuth);
up = rangeValue * sin(elevation);
position = [east; north; up];

J = zeros(3, 3);

J(1, 1) = cos(elevation) * sin(azimuth);
J(1, 2) = rangeValue * cos(elevation) * cos(azimuth);
J(1, 3) = -rangeValue * sin(elevation) * sin(azimuth);

J(2, 1) = cos(elevation) * cos(azimuth);
J(2, 2) = -rangeValue * cos(elevation) * sin(azimuth);
J(2, 3) = -rangeValue * sin(elevation) * cos(azimuth);

J(3, 1) = sin(elevation);
J(3, 2) = 0;
J(3, 3) = rangeValue * cos(elevation);

sphericalCovariance = diag([sigmaRange^2, sigmaAzimuth^2, ...
                            sigmaElevation^2]);
positionCovariance = J * sphericalCovariance * J';
positionCovariance = positionCovariance + eye(3) * 1e-3;
end

