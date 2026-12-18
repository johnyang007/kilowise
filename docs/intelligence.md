# Estimates and checks

Everything here runs on the device over synchronized TeslaMate history. Nothing is uploaded and nothing is machine learning.

## Charging forecast

While the car is charging, the app forecasts the charge level over time and when it reaches the limit (`ChargeProjection`).

- **Below 10 kW** the rate is treated as constant, because the charger is the limit rather than the pack.
- **Above 10 kW** it uses the taper this car has shown in earlier fast charges (`ChargeCurveProfile`), scaled to the present reading.
- **Until there is enough history** it fits one decay parameter to the present rate and the car's own time-to-limit.

The finish is anchored on the car's own estimate. Times are listed for each ten percent up to the limit, never past it. With no usable reading there is no forecast, and only measured data is shown.

## Battery health

Capacity is estimated from the energy taken and the change in level at the end of each charge, and compared with the capacity when new. That comes from the pack named by the VIN, from history, or from what the owner enters in **Settings → Vehicle file**. It is an estimate, not a diagnostic.

## Notable changes

After each successful history sync the app compares recent consumption with the car's earlier baseline, and can send an alert when it is more than 12% higher. It is a prompt to look, not a diagnosis.

## Notifications

Permission is requested only after the owner turns notifications on. Low battery, software updates and a finished charge are evaluated when the vehicle refreshes; the expected end of a charge is scheduled locally so it can fire after the app closes. The consumption alert is sent at most once a week. Every identifier carries the server and vehicle. Preferences and deduplication state stay on the device.
