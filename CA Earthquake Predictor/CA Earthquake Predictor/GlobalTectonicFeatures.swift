

import Foundation
import CoreLocation

nonisolated struct TectonicLine: Identifiable, Sendable {
    let id: String
    let name: String
    let kind: Kind
    let coordinates: [CLLocationCoordinate2D]

    enum Kind: String, Sendable {
        case faultLine
        case subductionZone
    }
}

nonisolated struct VolcanoLocation: Identifiable, Sendable {
    let id: String
    let name: String
    let region: String
    let latitude: Double
    let longitude: Double
    let elevationMeters: Int

    var coordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }
}

nonisolated enum GlobalTectonicFeatures {
    static let faultLines: [TectonicLine] = [
        TectonicLine(
            id: "fault-san-andreas",
            name: "San Andreas Fault",
            kind: .faultLine,
            coordinates: [
                .init(latitude: 32.72, longitude: -115.40),
                .init(latitude: 34.05, longitude: -117.10),
                .init(latitude: 35.70, longitude: -120.30),
                .init(latitude: 37.76, longitude: -122.48),
                .init(latitude: 38.90, longitude: -123.69),
                .init(latitude: 40.30, longitude: -124.35)
            ]
        ),
        TectonicLine(
            id: "fault-queen-charlotte-fairweather",
            name: "Queen Charlotte – Fairweather Fault",
            kind: .faultLine,
            coordinates: [
                .init(latitude: 51.50, longitude: -131.00),
                .init(latitude: 54.50, longitude: -133.50),
                .init(latitude: 58.85, longitude: -137.90),
                .init(latitude: 60.10, longitude: -139.50)
            ]
        ),
        TectonicLine(
            id: "fault-denali",
            name: "Denali Fault",
            kind: .faultLine,
            coordinates: [
                .init(latitude: 60.20, longitude: -139.00),
                .init(latitude: 62.50, longitude: -144.00),
                .init(latitude: 63.50, longitude: -149.00),
                .init(latitude: 62.80, longitude: -155.00)
            ]
        ),
        TectonicLine(
            id: "fault-north-anatolian",
            name: "North Anatolian Fault",
            kind: .faultLine,
            coordinates: [
                .init(latitude: 40.70, longitude: 29.90),
                .init(latitude: 40.85, longitude: 34.50),
                .init(latitude: 39.80, longitude: 39.50),
                .init(latitude: 38.90, longitude: 42.50)
            ]
        ),
        TectonicLine(
            id: "fault-east-anatolian-dead-sea",
            name: "East Anatolian & Dead Sea Transform",
            kind: .faultLine,
            coordinates: [
                .init(latitude: 29.50, longitude: 35.00),
                .init(latitude: 33.00, longitude: 35.60),
                .init(latitude: 36.20, longitude: 36.20),
                .init(latitude: 37.50, longitude: 37.00),
                .init(latitude: 39.50, longitude: 40.50)
            ]
        ),
        TectonicLine(
            id: "fault-himalayan-frontal",
            name: "Himalayan Main Frontal Thrust",
            kind: .faultLine,
            coordinates: [
                .init(latitude: 33.50, longitude: 74.00),
                .init(latitude: 30.30, longitude: 78.00),
                .init(latitude: 27.70, longitude: 85.30),
                .init(latitude: 27.10, longitude: 92.50),
                .init(latitude: 28.00, longitude: 96.00)
            ]
        ),
        TectonicLine(
            id: "fault-kunlun-altyn-tagh",
            name: "Altyn Tagh – Kunlun Fault System",
            kind: .faultLine,
            coordinates: [
                .init(latitude: 39.50, longitude: 85.00),
                .init(latitude: 37.50, longitude: 92.00),
                .init(latitude: 35.60, longitude: 94.00),
                .init(latitude: 35.30, longitude: 100.50)
            ]
        ),
        TectonicLine(
            id: "fault-sagaing",
            name: "Sagaing Fault",
            kind: .faultLine,
            coordinates: [
                .init(latitude: 16.50, longitude: 97.50),
                .init(latitude: 19.75, longitude: 96.20),
                .init(latitude: 22.00, longitude: 96.10),
                .init(latitude: 24.50, longitude: 96.50)
            ]
        ),
        TectonicLine(
            id: "fault-east-african-rift",
            name: "East African Rift System",
            kind: .faultLine,
            coordinates: [
                .init(latitude: 11.50, longitude: 41.50),
                .init(latitude: 7.00, longitude: 38.70),
                .init(latitude: 0.30, longitude: 36.10),
                .init(latitude: -3.20, longitude: 35.50),
                .init(latitude: -11.50, longitude: 34.50),
                .init(latitude: -16.50, longitude: 35.00)
            ]
        ),
        TectonicLine(
            id: "fault-alpine-nz",
            name: "Alpine Fault (New Zealand)",
            kind: .faultLine,
            coordinates: [
                .init(latitude: -45.40, longitude: 167.20),
                .init(latitude: -43.90, longitude: 169.30),
                .init(latitude: -42.50, longitude: 171.60),
                .init(latitude: -41.40, longitude: 173.50)
            ]
        ),
        TectonicLine(
            id: "fault-motagua-polochic",
            name: "Motagua – Polochic Fault Zone",
            kind: .faultLine,
            coordinates: [
                .init(latitude: 15.70, longitude: -92.20),
                .init(latitude: 14.90, longitude: -90.50),
                .init(latitude: 15.50, longitude: -88.60)
            ]
        )
    ]

    static let subductionZones: [TectonicLine] = [
        TectonicLine(
            id: "subduction-cascadia",
            name: "Cascadia Subduction Zone",
            kind: .subductionZone,
            coordinates: [
                .init(latitude: 40.35, longitude: -124.60),
                .init(latitude: 43.00, longitude: -125.00),
                .init(latitude: 46.50, longitude: -125.20),
                .init(latitude: 49.00, longitude: -126.80),
                .init(latitude: 50.50, longitude: -128.50)
            ]
        ),
        TectonicLine(
            id: "subduction-alaska-aleutian",
            name: "Alaska–Aleutian Trench",
            kind: .subductionZone,
            coordinates: [
                .init(latitude: 59.50, longitude: -145.00),
                .init(latitude: 56.00, longitude: -155.00),
                .init(latitude: 53.00, longitude: -165.00),
                .init(latitude: 51.50, longitude: -175.00),
                .init(latitude: 52.80, longitude: 173.00),
                .init(latitude: 55.00, longitude: 163.00)
            ]
        ),
        TectonicLine(
            id: "subduction-kuril-kamchatka",
            name: "Kuril–Kamchatka Trench",
            kind: .subductionZone,
            coordinates: [
                .init(latitude: 55.50, longitude: 162.50),
                .init(latitude: 51.00, longitude: 158.50),
                .init(latitude: 46.50, longitude: 153.50),
                .init(latitude: 42.00, longitude: 146.00)
            ]
        ),
        TectonicLine(
            id: "subduction-japan-trench",
            name: "Japan Trench",
            kind: .subductionZone,
            coordinates: [
                .init(latitude: 41.50, longitude: 144.50),
                .init(latitude: 38.20, longitude: 143.90),
                .init(latitude: 35.00, longitude: 141.50)
            ]
        ),
        TectonicLine(
            id: "subduction-nankai-ryukyu",
            name: "Nankai Trough & Ryukyu Trench",
            kind: .subductionZone,
            coordinates: [
                .init(latitude: 34.50, longitude: 138.00),
                .init(latitude: 32.50, longitude: 133.50),
                .init(latitude: 29.00, longitude: 130.50),
                .init(latitude: 25.50, longitude: 126.50),
                .init(latitude: 23.80, longitude: 122.50)
            ]
        ),
        TectonicLine(
            id: "subduction-mariana-izu-bonin",
            name: "Izu–Bonin & Mariana Trench",
            kind: .subductionZone,
            coordinates: [
                .init(latitude: 34.50, longitude: 141.00),
                .init(latitude: 27.00, longitude: 143.00),
                .init(latitude: 20.00, longitude: 146.50),
                .init(latitude: 13.50, longitude: 145.50),
                .init(latitude: 11.30, longitude: 142.20)
            ]
        ),
        TectonicLine(
            id: "subduction-philippine",
            name: "Philippine Trench",
            kind: .subductionZone,
            coordinates: [
                .init(latitude: 14.50, longitude: 124.50),
                .init(latitude: 10.00, longitude: 126.50),
                .init(latitude: 5.50, longitude: 127.50)
            ]
        ),
        TectonicLine(
            id: "subduction-sunda-java",
            name: "Sunda Megathrust (Sumatra–Java)",
            kind: .subductionZone,
            coordinates: [
                .init(latitude: 12.00, longitude: 92.00),
                .init(latitude: 5.00, longitude: 94.00),
                .init(latitude: -2.00, longitude: 99.00),
                .init(latitude: -6.50, longitude: 104.50),
                .init(latitude: -9.50, longitude: 113.00),
                .init(latitude: -10.50, longitude: 120.50)
            ]
        ),
        TectonicLine(
            id: "subduction-tonga-kermadec-hikurangi",
            name: "Tonga–Kermadec–Hikurangi Subduction Zone",
            kind: .subductionZone,
            coordinates: [
                .init(latitude: -15.50, longitude: -173.00),
                .init(latitude: -22.00, longitude: -174.50),
                .init(latitude: -29.00, longitude: -177.50),
                .init(latitude: -36.00, longitude: -178.00),
                .init(latitude: -41.50, longitude: 176.00)
            ]
        ),
        TectonicLine(
            id: "subduction-middle-america",
            name: "Middle America Trench",
            kind: .subductionZone,
            coordinates: [
                .init(latitude: 19.00, longitude: -105.00),
                .init(latitude: 15.50, longitude: -98.00),
                .init(latitude: 13.50, longitude: -91.00),
                .init(latitude: 9.50, longitude: -85.00)
            ]
        ),
        TectonicLine(
            id: "subduction-peru-chile",
            name: "Peru–Chile Trench",
            kind: .subductionZone,
            coordinates: [
                .init(latitude: -4.00, longitude: -81.50),
                .init(latitude: -12.00, longitude: -77.80),
                .init(latitude: -20.00, longitude: -71.20),
                .init(latitude: -28.00, longitude: -71.80),
                .init(latitude: -35.00, longitude: -73.00),
                .init(latitude: -42.00, longitude: -74.80),
                .init(latitude: -46.00, longitude: -75.80)
            ]
        ),
        TectonicLine(
            id: "subduction-hellenic",
            name: "Hellenic Subduction Zone",
            kind: .subductionZone,
            coordinates: [
                .init(latitude: 38.50, longitude: 19.80),
                .init(latitude: 36.00, longitude: 21.80),
                .init(latitude: 34.50, longitude: 25.50),
                .init(latitude: 35.50, longitude: 29.50)
            ]
        ),
        TectonicLine(
            id: "subduction-lesser-antilles",
            name: "Lesser Antilles Subduction Zone",
            kind: .subductionZone,
            coordinates: [
                .init(latitude: 18.50, longitude: -63.00),
                .init(latitude: 15.00, longitude: -60.50),
                .init(latitude: 11.50, longitude: -59.50)
            ]
        )
    ]

    static let volcanoes: [VolcanoLocation] = [
        VolcanoLocation(id: "volc-rainier", name: "Mount Rainier", region: "Washington, USA", latitude: 46.8523, longitude: -121.7603, elevationMeters: 4392),
        VolcanoLocation(id: "volc-st-helens", name: "Mount St. Helens", region: "Washington, USA", latitude: 46.1914, longitude: -122.1956, elevationMeters: 2549),
        VolcanoLocation(id: "volc-lassen", name: "Lassen Peak", region: "California, USA", latitude: 40.4882, longitude: -121.5050, elevationMeters: 3187),
        VolcanoLocation(id: "volc-kilauea", name: "Kīlauea", region: "Hawaii, USA", latitude: 19.4069, longitude: -155.2834, elevationMeters: 1247),
        VolcanoLocation(id: "volc-mauna-loa", name: "Mauna Loa", region: "Hawaii, USA", latitude: 19.4721, longitude: -155.5922, elevationMeters: 4169),
        VolcanoLocation(id: "volc-popocatepetl", name: "Popocatépetl", region: "Puebla/Mexico, Mexico", latitude: 19.0222, longitude: -98.6278, elevationMeters: 5426),
        VolcanoLocation(id: "volc-fuego", name: "Volcán de Fuego", region: "Guatemala", latitude: 14.4736, longitude: -90.8806, elevationMeters: 3763),
        VolcanoLocation(id: "volc-nevado-del-ruiz", name: "Nevado del Ruiz", region: "Colombia", latitude: 4.8950, longitude: -75.3220, elevationMeters: 5321),
        VolcanoLocation(id: "volc-cotopaxi", name: "Cotopaxi", region: "Ecuador", latitude: -0.6806, longitude: -78.4378, elevationMeters: 5897),
        VolcanoLocation(id: "volc-villarrica", name: "Villarrica", region: "Araucanía, Chile", latitude: -39.4200, longitude: -71.9300, elevationMeters: 2847),
        VolcanoLocation(id: "volc-etna", name: "Mount Etna", region: "Sicily, Italy", latitude: 37.7510, longitude: 14.9934, elevationMeters: 3357),
        VolcanoLocation(id: "volc-stromboli", name: "Stromboli", region: "Aeolian Islands, Italy", latitude: 38.7890, longitude: 15.2130, elevationMeters: 924),
        VolcanoLocation(id: "volc-santorini", name: "Santorini", region: "Cyclades, Greece", latitude: 36.4040, longitude: 25.3960, elevationMeters: 367),
        VolcanoLocation(id: "volc-hekla", name: "Hekla", region: "Iceland", latitude: 63.9830, longitude: -19.7000, elevationMeters: 1488),
        VolcanoLocation(id: "volc-nyiragongo", name: "Mount Nyiragongo", region: "DR Congo", latitude: -1.5200, longitude: 29.2500, elevationMeters: 3470),
        VolcanoLocation(id: "volc-kilimanjaro", name: "Mount Kilimanjaro", region: "Tanzania", latitude: -3.0674, longitude: 37.3556, elevationMeters: 5895),
        VolcanoLocation(id: "volc-fuji", name: "Mount Fuji", region: "Honshu, Japan", latitude: 35.3606, longitude: 138.7274, elevationMeters: 3776),
        VolcanoLocation(id: "volc-klyuchevskoy", name: "Klyuchevskoy", region: "Kamchatka, Russia", latitude: 56.0560, longitude: 160.6420, elevationMeters: 4835),
        VolcanoLocation(id: "volc-mayon", name: "Mayon Volcano", region: "Luzon, Philippines", latitude: 13.2572, longitude: 123.6856, elevationMeters: 2463),
        VolcanoLocation(id: "volc-pinatubo", name: "Mount Pinatubo", region: "Luzon, Philippines", latitude: 15.1300, longitude: 120.3500, elevationMeters: 1486),
        VolcanoLocation(id: "volc-krakatoa", name: "Anak Krakatoa", region: "Sunda Strait, Indonesia", latitude: -6.1020, longitude: 105.4230, elevationMeters: 157),
        VolcanoLocation(id: "volc-merapi", name: "Mount Merapi", region: "Java, Indonesia", latitude: -7.5407, longitude: 110.4457, elevationMeters: 2910),
        VolcanoLocation(id: "volc-tambora", name: "Mount Tambora", region: "Sumbawa, Indonesia", latitude: -8.2500, longitude: 118.0000, elevationMeters: 2850),
        VolcanoLocation(id: "volc-ruapehu", name: "Mount Ruapehu", region: "North Island, New Zealand", latitude: -39.2817, longitude: 175.5650, elevationMeters: 2797),
        VolcanoLocation(id: "volc-erebus", name: "Mount Erebus", region: "Ross Island, Antarctica", latitude: -77.5300, longitude: 167.1500, elevationMeters: 3794)
    ]
}
