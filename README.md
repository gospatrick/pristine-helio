# ☀️ PRISTINE HELIO

### Smart Solar Panel Monitoring and Intelligent Maintenance Recommendation System

\<p align="center">   \<strong>Monitor. Analyze. Optimize. Maintain.\</strong> \</p>

\<p align="center">   An IoT-based retrofit solution for intelligent solar panel monitoring and maintenance. \</p>

---

## 1. Project Overview

**Pristine Helio** is an IoT-based solar panel monitoring and maintenance recommendation system developed to monitor solar panel operating conditions, analyze performance variations, and help identify potential dust-related efficiency losses.

Solar panels are continuously exposed to environmental factors such as dust accumulation, temperature fluctuations, humidity, and variations in sunlight intensity. These factors can affect photovoltaic performance and reduce energy generation.

Conventional solar panel maintenance often depends on manual inspection and fixed cleaning schedules. This approach may result in unnecessary cleaning or delayed maintenance.

Pristine Helio addresses these challenges through a retrofit monitoring system built around an ESP32 microcontroller, electrical and environmental sensors, and a cross-platform Flutter application.

The system aims to provide:

- Real-time solar panel electrical monitoring.
- Environmental condition monitoring.
- Solar power calculation and performance analysis.
- Dust-related performance degradation assessment.
- Intelligent cleaning recommendations.
- Estimated cleaning-related performance improvement percentage.
- Historical performance monitoring and visualization.
- Centralized monitoring through a Flutter application.

The primary objective is to make solar panel maintenance more informed, accessible, and data-driven without requiring users to replace their existing solar installations.

---

## 2. Problem Statement

Solar panel installations experience performance variations due to environmental and operational conditions.

Some common challenges include:

1. Dust accumulation on solar panel surfaces.
2. Reduced sunlight transmission caused by surface contamination.
3. Temperature-related performance variations.
4. Lack of continuous electrical performance monitoring.
5. Manual and unnecessary cleaning schedules.
6. Difficulty identifying the actual reason for reduced energy generation.

Without continuous monitoring and suitable reference measurements, it can be difficult to determine whether a solar panel requires maintenance.

Pristine Helio aims to address these problems by combining sensor-based monitoring with performance analysis and maintenance recommendations.

---

## 3. Project Objectives

- Develop an affordable retrofit solar monitoring solution.
- Integrate an ESP32-based monitoring architecture.
- Collect electrical and environmental sensor readings.
- Monitor solar panel voltage, current, and power.
- Evaluate environmental conditions affecting solar generation.
- Identify possible dust-related performance degradation.
- Calculate estimated cleaning-related performance improvement.
- Display monitoring data through a Flutter application.
- Provide historical performance information.
- Develop a scalable architecture for future AI-based predictive maintenance.

---

## 4. System Architecture

Pristine Helio follows a hardware-to-application architecture consisting of three main layers.

### Layer 1: Hardware Monitoring

The ESP32 collects electrical and environmental measurements from the connected sensors.

### Layer 2: Data Processing and Analysis

The collected measurements are processed to calculate electrical power, evaluate operating conditions, and compare observed performance with calibrated reference measurements.

### Layer 3: Application and Visualization

The Flutter application presents monitoring information, historical trends, operating status, and cleaning recommendations.

### High-Level Architecture

```text
                  SOLAR PANEL
                       |
                       v
                ESP32 MICROCONTROLLER
                       |
          +------------+------------+
          |                         |
          v                         v
    ELECTRICAL SENSORS       ENVIRONMENTAL SENSORS
          |                         |
      INA226                   SHT31
  Voltage / Current       Temperature / Humidity
          |                         |
          |                    DS18B20
          |                Panel Temperature
          |                         |
          +------------+------------+
                       |
                       v
                SENSOR DATA
                       |
                       v
                DATA PROCESSING
                       |
           +-----------+-----------+
           |                       |
           v                       v
      PERFORMANCE              ENVIRONMENTAL
       ANALYSIS                  ANALYSIS
           |                       |
           +-----------+-----------+
                       |
                       v
               DATA COMMUNICATION
                       |
                +------+------+
                |             |
                v             v
             FIREBASE      LOCAL API
                |             |
                +------+------+
                       |
                       v
                FLUTTER APP
                       |
          +------------+------------+
          |            |            |
          v            v            v
       OVERVIEW     READINGS      TRENDS
          |
          v
    CLEANING RECOMMENDATION
          |
          v
    ESTIMATED PERFORMANCE
       IMPROVEMENT (%)
```

*The diagram represents the intended complete system architecture. Hardware and communication components are integrated and validated progressively.*

---

## 5. Hardware Components

The hardware architecture is designed around an ESP32 microcontroller and sensor-based monitoring.

| Component                  | Function                                    |
| -------------------------- | ------------------------------------------- |
| ESP32 / ESP32-S3           | Main microcontroller                        |
| INA226                     | Voltage, current, and power monitoring      |
| SHT31                      | Ambient temperature and humidity monitoring |
| DS18B20                    | Solar panel temperature monitoring          |
| Light intensity sensor     | Measures surrounding light intensity        |
| Battery monitoring circuit | Monitors power supply condition             |
| Dust detection mechanism   | Supports dust-related assessment            |

### 5.1 ESP32 Microcontroller

The ESP32 acts as the central processing unit of the monitoring system.

Responsibilities:

- Collect sensor readings.
- Process electrical measurements.
- Calculate solar panel power.
- Monitor environmental conditions.
- Prepare data for communication.
- Support local API or cloud-based communication.

### 5.2 INA226 – Electrical Monitoring

The INA226 is used for electrical monitoring.

It provides measurements including:

- Bus voltage.
- Current.
- Power.

Power calculation:

[
P = V \times I
]

Where:

- P = Electrical power in watts.
- V = Voltage in volts.
- I = Current in amperes.

These measurements are used to evaluate solar panel electrical performance.

### 5.3 SHT31 – Environmental Monitoring

The SHT31 environmental sensor monitors:

- Ambient temperature.
- Relative humidity.

Environmental readings provide additional context for evaluating changes in solar panel performance.

### 5.4 DS18B20 – Panel Temperature Monitoring

The DS18B20 temperature sensor is intended to monitor solar panel temperature.

Panel temperature is important because photovoltaic output can change as operating temperature varies.

### 5.5 Dust Detection

Dust accumulation is one of the main maintenance factors considered by Pristine Helio.

The system's dust-related assessment should distinguish actual surface contamination from other causes of reduced power generation.

Environmental particulate measurements alone cannot establish how much dust has accumulated directly on the solar panel surface.

Therefore, surface-dust detection and electrical performance comparison are considered important parts of the system's ongoing development.

---

## 6. Flutter Application

The Pristine Helio application is developed using Flutter to provide a cross-platform monitoring interface.

The application is designed to organize solar panel information into different sections.

### 6.1 Overview Dashboard

The Overview section acts as the central monitoring interface.

It is designed to display:

- Overall solar panel operating status.
- Current voltage.
- Current measurements.
- Power generation.
- Ambient temperature.
- Humidity.
- Panel temperature.
- Battery status.
- Cleaning recommendation status.
- Estimated cleaning-related performance improvement.

### 6.2 Readings

The Readings section provides access to sensor measurements.

It organizes electrical and environmental information so that users can understand the current operating conditions of their solar panel.

### 6.3 Performance Trends

Historical monitoring data can be visualized using charts.

The application is designed to support:

- Voltage trends.
- Current trends.
- Power trends.
- Environmental measurements.
- Weekly performance analysis.

### 6.4 Cleaning Recommendation

The cleaning recommendation feature evaluates available sensor readings and reference measurements.

It is designed to help users understand when solar panel inspection or cleaning may be necessary.

### 6.5 Profile and Services

The application also includes Profile and Services sections for organizing user-related information and maintenance-related functionality.

---

## 7. Intelligent Cleaning Recommendation System

The cleaning recommendation mechanism is one of the central features of Pristine Helio.

Dust accumulation can reduce the sunlight reaching photovoltaic cells and contribute to reduced electrical output.

However, reduced power does not automatically mean that a solar panel is dirty.

Performance can also be affected by:

- Cloud coverage.
- Changing light intensity.
- Panel temperature.
- Shading.
- Electrical connection issues.
- Other environmental conditions.

Therefore, the system is designed to compare solar panel performance under comparable environmental conditions.

### 7.1 Data Required

The cleaning recommendation mechanism considers:

| Parameter           | Purpose                       |
| ------------------- | ----------------------------- |
| Panel voltage       | Electrical performance        |
| Panel current       | Electrical performance        |
| Calculated power    | Overall output                |
| Light intensity     | Available sunlight            |
| Panel temperature   | Temperature-related variation |
| Ambient temperature | Environmental context         |
| Humidity            | Environmental context         |
| Reference output    | Performance comparison        |

### 7.2 Recommendation Process

1. Collect sensor measurements.
2. Validate the available readings.
3. Calculate current electrical power.
4. Evaluate environmental conditions.
5. Compare current output with an appropriate reference.
6. Identify possible performance degradation.
7. Evaluate whether dust-related maintenance is justified.
8. Generate a cleaning recommendation.

### 7.3 Cleaning Recommendation Efficiency Percentage

The application is designed to display an estimated performance improvement percentage associated with cleaning.

A simplified performance-loss calculation is:

[
E = \frac{P\_{ref}-P\_{current}}{P\_{ref}}\times100
]

Where:

- E = Estimated performance reduction percentage.
- P_ref = Expected clean-panel power under comparable conditions.
- P_current = Currently measured power.

For example, if the calibrated reference output is 100 W and the observed output is 90 W:

[
E = \frac{100-90}{100}\times100
]

[
E = 10%
]

This indicates a 10% difference from the reference output, not a guaranteed 10% improvement after cleaning.

The actual cleaning-related improvement must be validated through comparable before-and-after measurements.

### 7.4 Recommendation Reliability

To improve recommendation reliability, the system should consider:

- Sensor validity.
- Reference measurement quality.
- Environmental comparability.
- Historical performance.
- Measurement consistency.

When insufficient data is available, the system should avoid generating misleading cleaning recommendations.

---

## 8. Software Technologies

| Technology                 | Purpose                                |
| -------------------------- | -------------------------------------- |
| Flutter                    | Cross-platform application development |
| Dart                       | Application programming language       |
| ESP32                      | Embedded hardware controller           |
| C / C++                    | Embedded programming                   |
| Firebase Realtime Database | Cloud data communication and storage   |
| fl_chart                   | Data visualization                     |
| Provider                   | State management                       |
| Google Fonts               | Application typography                 |
| Git                        | Version control                        |
| GitHub                     | Source code hosting                    |

### Flutter Packages

- `provider` – State management.
- `fl_chart` – Graphs and performance visualization.
- `google_fonts` – Application typography.

---

## 9. Application Architecture and Data Communication

The application is designed with a modular architecture to separate presentation, data processing, and sensor communication.

### Data Communication

The system supports an architecture involving:

- ESP32 sensor data collection.
- Local HTTP API communication.
- Firebase Realtime Database integration.
- Flutter-side data parsing.
- Application state management.

### Firebase Configuration

The planned Firebase integration uses:

| Field             | Configuration           |
| ----------------- | ----------------------- |
| Project           | pristine-helio-retrofit |
| Database path     | `/SolarMonitoring`      |
| Device identifier | `SOLAR`                 |

Firebase configuration and local HTTP communication are supported by the application architecture.

The final end-to-end hardware-to-cloud integration and sensor validation remain separate verification tasks.

---

## 10. Project Development Status

Pristine Helio is being developed through progressive hardware and software integration.

| Module                                    | Development status                  |
| ----------------------------------------- | ----------------------------------- |
| Flutter application interface             | Developed                           |
| Overview dashboard                        | Developed                           |
| Readings interface                        | Developed                           |
| Profile and Services sections             | Developed                           |
| Chart visualization                       | Developed                           |
| Provider state management                 | Implemented                         |
| Firebase data adapter and parsing         | Implemented                         |
| Local HTTP communication support          | Implemented                         |
| ESP32 prototype firmware                  | Initial stage developed             |
| Complete electrical sensor integration    | Requires validation                 |
| Complete environmental sensor integration | Requires validation                 |
| Cleaning recommendation calculation       | Requires calibration and validation |
| Cleaning improvement percentage           | Requires real-world validation      |
| End-to-end live hardware integration      | Requires verification               |

*Development status refers to the available software and prototype work; it does not imply that every hardware feature has been verified in a live installation.*

---

## 11. Installation and Setup

### Prerequisites

- Flutter SDK.
- Dart SDK.
- Android Studio or Visual Studio Code.
- Git.
- ESP32 development environment.
- Required sensor libraries and hardware drivers.

### Step 1: Clone the Repository

```bash
git clone https://github.com/gospatrick/pristine-helio.git
```

### Step 2: Navigate to the Project

```bash
cd pristine-helio
```

### Step 3: Install Dependencies

```bash
flutter pub get
```

### Step 4: Check Flutter Environment

```bash
flutter doctor
```

### Step 5: Run the Application

```bash
flutter run
```

### Step 6: Build Android Release APK

```bash
flutter build apk --release
```

The generated APK is located at:

```text
build/app/outputs/flutter-apk/app-release.apk
```

---

## 12. Testing and Validation

Testing is important to ensure that the monitoring system produces reliable readings and meaningful recommendations.

The project validation process includes:

### Hardware Validation

- Verify ESP32 communication.
- Validate sensor readings.
- Check voltage and current measurements.
- Verify temperature and humidity readings.
- Compare sensor output against suitable reference instruments.

### Application Validation

- Verify sensor data parsing.
- Check dashboard updates.
- Validate chart rendering.
- Test application state management.
- Check local and cloud communication.
- Verify handling of missing or stale readings.

### Cleaning Recommendation Validation

- Establish clean-panel reference measurements.
- Collect measurements under comparable sunlight conditions.
- Evaluate performance differences.
- Compare recommendations with actual panel conditions.
- Validate estimated improvement using before-and-after measurements.

---

## 13. Future Enhancements

Potential future improvements include:

1. **AI-Based Performance Prediction** – Use historical monitoring data to identify potential performance degradation.
2. **Advanced Surface Dust Detection** – Improve direct detection of dust accumulation on the solar panel.
3. **Predictive Maintenance** – Identify possible maintenance requirements using historical trends.
4. **Automated Notifications** – Send alerts when inspection or cleaning is recommended.
5. **Multi-Panel Monitoring** – Support multiple solar panels from one application.
6. **Advanced Cloud Analytics** – Improve historical data processing and reporting.
7. **Energy Generation Forecasting** – Estimate future energy generation using environmental and historical measurements.
8. **Maintenance History** – Maintain records of inspections and cleaning activities.

---

## 14. Real-World Applications

- Residential rooftop solar installations.
- Commercial solar power systems.
- Small-scale solar farms.
- Educational renewable energy laboratories.
- Existing solar installations requiring retrofit monitoring.

---

## 15. Project Information

| Field                 | Details                                   |
| --------------------- | ----------------------------------------- |
| Project Name          | Pristine Helio                            |
| Project Category      | IoT / Renewable Energy / Smart Monitoring |
| Hardware Platform     | ESP32                                     |
| Application Framework | Flutter                                   |
| Programming Languages | Dart, C/C++                               |
| Database              | Firebase Realtime Database                |
| Monitoring Approach   | Sensor-based monitoring                   |
| Project Type          | Hardware + Software                       |
| Development Approach  | Retrofit solar monitoring                 |

---

## 16. Repository

**GitHub:** [https://github.com/gospatrick/pristine-helio](https://github.com/gospatrick/pristine-helio)

The repository contains the project source code and development resources.

---

## 17. License

This project is currently maintained as an individual development project. Licensing and redistribution terms will be defined separately.

---

\<p align="center">
&#x20; \<strong>PRISTINE HELIO ☀️\</strong>
&#x20; \<br>
&#x20; \<em>Smarter Monitoring. Better Solar Maintenance.\</em>
\</p>
