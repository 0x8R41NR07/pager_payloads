-- Synthetic recon.db for AP Dossier tests. Schema is PineAP's real recon.db
-- (sqlite3 /root/recon/recon.db .schema on firmware 2.1.0); rows are invented.
-- No real captures. run.sh builds a throwaway .db from this.
CREATE TABLE hak5(version INT,created INT,uuid TEXT);
CREATE TABLE scan(id INTEGER PRIMARY KEY AUTOINCREMENT,uuid TEXT,time INT,name TEXT);
CREATE TABLE wifi_device(hash INT PRIMARY KEY,scan INT,mac TEXT,time INT,signal INT,freq INT,packets INT,UNIQUE(hash) ON CONFLICT REPLACE);
CREATE TABLE ssid(hash INT PRIMARY KEY,wifi_device INT,scan INT,type INT,bssid TEXT,ssid BLOB,hidden INT,time INT,signal INT,freq INT,channel INT,encryption INT,UNIQUE(hash) ON CONFLICT REPLACE);
CREATE TABLE handshake(hash INT PRIMARY KEY,scan INT,stahash INT,aphash INT,time INT,beacon BLOB,hs1 BLOB,hs2 BLOB,hs3 BLOB,hs4 BLOB,UNIQUE(hash) ON CONFLICT REPLACE);
CREATE TABLE hostap_client(id INT PRIMARY KEY,scan INT,hash INT,mac TEXT,ssid BLOB,connected_time INT,disconnected_time INT);

-- AP: HomeNet  c0:c7:0a:4c:6c:a0  (wifi_device hash 1001)
INSERT INTO wifi_device VALUES(1001,1,'c0:c7:0a:4c:6c:a0',1733220000,-48,2437,142);
INSERT INTO ssid VALUES(2001,1001,1,8,'c0:c7:0a:4c:6c:a0','HomeNet',0,1733220000,-48,2437,6,2);
-- sibling radio: HomeNet-5G  c0:c7:0a:4c:6c:a1  (same first 5 octets)
INSERT INTO wifi_device VALUES(1002,1,'c0:c7:0a:4c:6c:a1',1733220050,-52,5220,88);
INSERT INTO ssid VALUES(2002,1002,1,8,'c0:c7:0a:4c:6c:a1','HomeNet-5G',0,1733220050,-52,5220,44,2);
-- unrelated AP
INSERT INTO wifi_device VALUES(1003,1,'aa:bb:cc:dd:ee:ff',1733220100,-70,2412,40);
INSERT INTO ssid VALUES(2003,1003,1,8,'aa:bb:cc:dd:ee:ff','CoffeeWiFi',0,1733220100,-70,2412,1,0);
-- two client stations with handshakes against HomeNet (aphash 1001)
INSERT INTO wifi_device VALUES(3001,1,'11:aa:22:bb:33:cc',1733220005,-55,2437,20);
INSERT INTO wifi_device VALUES(3002,1,'44:dd:55:ee:66:ff',1733220010,-61,2437,12);
INSERT INTO handshake VALUES(4001,1,3001,1001,1733220006,x'00',x'01',x'02',NULL,NULL);
INSERT INTO handshake VALUES(4002,1,3002,1001,1733220012,x'00',x'01',x'02',x'03',x'04');
