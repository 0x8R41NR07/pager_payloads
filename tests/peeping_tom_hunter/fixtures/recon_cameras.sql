-- Synthetic recon.db for PEEPING TOM HUNTER engine tests. Schema matches the on-device
-- recon.db (subset: wifi_device + ssid). No real captures.
CREATE TABLE wifi_device(hash INT PRIMARY KEY,scan INT,mac TEXT,time INT,signal INT,freq INT,packets INT);
CREATE TABLE ssid(hash INT PRIMARY KEY,wifi_device INT,scan INT,type INT,bssid TEXT,ssid BLOB,hidden INT,time INT,signal INT,freq INT,channel INT,encryption INT);

-- 1) Wyze: OUI ec:71:db (high) + SSID "Wyze_1234" (high)  -> STRONG
INSERT INTO wifi_device VALUES(1,1,'EC:71:DB:AA:BB:01',1000,-45,2437,500);
INSERT INTO ssid        VALUES(101,1,1,8,'EC:71:DB:AA:BB:01','Wyze_1234',0,1000,-45,2437,6,2);

-- 2) Hikvision by OUI only (9c:b8:b5), neutral SSID "Garden"  -> STRONG (oui high)
INSERT INTO wifi_device VALUES(2,1,'9C:B8:B5:00:00:02',1000,-55,2437,300);
INSERT INTO ssid        VALUES(102,2,1,8,'9C:B8:B5:00:00:02','Garden',0,1000,-55,2437,6,2);

-- 3) Generic IP cam SSID "IPCAM-01" on a non-camera OUI  -> MAYBE (ssid med)
INSERT INTO wifi_device VALUES(3,1,'12:34:56:78:9A:03',1000,-60,5805,120);
INSERT INTO ssid        VALUES(103,3,1,8,'12:34:56:78:9A:03','IPCAM-01',0,1000,-60,5805,161,2);

-- 4) ESP32 smart-light: chipset OUI (68:02:b8) + neutral SSID "HomeLight".
--    After tightening the chipset OUIs are gone -> NOT flagged (was the old false positive).
INSERT INTO wifi_device VALUES(4,1,'68:02:B8:00:00:04',1000,-50,2412,80);
INSERT INTO ssid        VALUES(104,4,1,8,'68:02:B8:00:00:04','HomeLight',0,1000,-50,2412,1,2);

-- 5) Ordinary AP, no camera signal  -> NOT emitted
INSERT INTO wifi_device VALUES(5,1,'AA:BB:CC:DD:EE:05',1000,-48,2437,900);
INSERT INTO ssid        VALUES(105,5,1,8,'AA:BB:CC:DD:EE:05','CoffeeWiFi',0,1000,-48,2437,6,2);

-- 6) Reolink by SSID only ("Reolink_Front"), random OUI  -> STRONG (ssid high)
INSERT INTO wifi_device VALUES(6,1,'77:88:99:AA:BB:06',1000,-52,5180,36);
INSERT INTO ssid        VALUES(106,6,1,8,'77:88:99:AA:BB:06','Reolink_Front',0,1000,-52,5180,36,2);

-- 7) DIY cam by SSID "esp32cam-door" (high), random OUI  -> STRONG
INSERT INTO wifi_device VALUES(7,1,'10:52:1C:00:00:07',1000,-58,2462,60);
INSERT INTO ssid        VALUES(107,7,1,8,'10:52:1C:00:00:07','esp32cam-door',0,1000,-58,2462,11,2);

-- 8) Anchoring: SSID "Karlo's phone" must NOT match the 'arlo' pattern  -> NOT emitted
INSERT INTO wifi_device VALUES(8,1,'AA:00:11:22:33:08',1000,-70,2437,40);
INSERT INTO ssid        VALUES(108,8,1,8,'AA:00:11:22:33:08','Karlo''s phone',0,1000,-70,2437,6,2);

-- 9) Anchoring: SSID "StinkerBlinker" must NOT match the 'blink' pattern  -> NOT emitted
INSERT INTO wifi_device VALUES(9,1,'AA:00:11:22:33:09',1000,-71,2437,40);
INSERT INTO ssid        VALUES(109,9,1,8,'AA:00:11:22:33:09','StinkerBlinker',0,1000,-71,2437,6,2);

-- 10) TP-Link OUI (90:72:40) with a router SSID, no camera name  -> MAYBE (demoted med)
INSERT INTO wifi_device VALUES(10,1,'90:72:40:00:00:10',1000,-65,2437,200);
INSERT INTO ssid        VALUES(110,10,1,8,'90:72:40:00:00:10','FritzRepeater',0,1000,-65,2437,6,2);

-- 11) Bare Raspberry Pi OUI (b8:27:eb), neutral SSID "PiHole"  -> SUPPRESSED (lone low)
INSERT INTO wifi_device VALUES(11,1,'B8:27:EB:00:00:11',1000,-66,2437,50);
INSERT INTO ssid        VALUES(111,11,1,8,'B8:27:EB:00:00:11','PiHole',0,1000,-66,2437,6,2);

-- 12) TP-Link Tapo camera: OUI 90:72:40 (med) + SSID "Tapo_Cam_5678" (high)  -> STRONG
INSERT INTO wifi_device VALUES(12,1,'90:72:40:00:00:12',1000,-55,2437,120);
INSERT INTO ssid        VALUES(112,12,1,8,'90:72:40:00:00:12','Tapo_Cam_5678',0,1000,-55,2437,6,2);
