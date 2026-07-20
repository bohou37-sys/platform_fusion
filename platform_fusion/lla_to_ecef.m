function ecef = lla_to_ecef(llaDeg)
%LLA_TO_ECEF 将纬度、经度和高度转换为 ECEF 米制坐标。
semiMajorAxis = 6378137.0;
eccentricitySquared = 6.69437999014e-3;
latitude = llaDeg(1) * pi / 180;
longitude = llaDeg(2) * pi / 180;
altitude = llaDeg(3);
primeVertical = semiMajorAxis / ...
    sqrt(1 - eccentricitySquared * sin(latitude)^2);
ecef = [(primeVertical + altitude) * cos(latitude) * cos(longitude); ...
        (primeVertical + altitude) * cos(latitude) * sin(longitude); ...
        (primeVertical * (1 - eccentricitySquared) + altitude) * ...
            sin(latitude)];
end
