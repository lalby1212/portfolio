//+------------------------------------------------------------------+
//| ForexAverage_Trader_Learning.mq5                          v1.01   |
//| Forex Average LLC                                                 |
//|                                                                   |
//| TRADER LEARNING : le coach. Remplace le Trader.                   |
//| Il lit Devises, l'Analyste et le fichier commun des niveaux, et   |
//| parle en phrases claires, comme quelqu'un assis à côté de toi :   |
//| ce qu'il voit, la paire et pourquoi, ce qu'il faut faire.         |
//| Il applique les règles du Cahier de coach (1 à 10).               |
//| Aucune statistique. Observation seulement : le Gate exécute.      |
//+------------------------------------------------------------------+
#property copyright   "Forex Average LLC"
#property version     "1.01"
#property description "Trader Learning : le coach. Lit Devises, l'Analyste et les niveaux, et explique en phrases claires ce qu'il voit et ce qu'il faut faire. Observation seulement."
#property indicator_chart_window
#property indicator_buffers 0
#property indicator_plots   0

#include <Generic\HashMap.mqh>
#include <ForexAverage_Levels.mqh>

input group "=== Panneau ==="
input int  InpX        = 560;    // Position X de départ (ensuite : glisser l'en-tête)
input int  InpY        = 60;     // Position Y de départ
input int  InpScale    = 100;    // Taille en % (50 à 200)
input int  InpTextFix  = 0;      // Correction de mesure du texte en % (0 = auto)

input group "=== Symboles ==="
input string InpPrefix = "";     // Préfixe des symboles chez ton courtier
input string InpSuffix = "";     // Suffixe des symboles

input group "=== Lecture ==="
input double InpZoneAtr  = 0.3;  // Demi-largeur d'une zone (ATR M15)
input double InpReachAtr = 1.5;  // Zone d'entrée « à portée » à moins de (ATR M15)
input int    InpLeaders  = 3;    // Leaders sur zone majeure : à partir de combien de paires on attend
input bool   InpAllow2x2 = false;// Proposer aussi le 2×2 (la règle : 1×1, 2×1, 1×2)

input group "=== Alertes ==="
input bool InpPush     = true;   // Notification sur le téléphone (MT5 : Outils > Options > Notifications)
input bool InpSound    = true;   // Son dans MT5
input bool InpAlertBox = false;  // Fenêtre d'alerte MT5

//==================================================================
//  APPARENCE
//==================================================================
#define PFX     "FATL_"
#define FONT    "Segoe UI"
#define FONTB   "Segoe UI Semibold"
#define C_BG    C'0x1A,0x1E,0x25'
#define C_HEAD  C'0x15,0x19,0x20'
#define C_LINE  C'0x2C,0x32,0x3C'
#define C_VBG   C'0x1F,0x26,0x30'
#define C_TODO  C'0x23,0x2A,0x35'
#define C_TODOB C'0x36,0x40,0x4E'
#define C_CTL   C'0x26,0x2B,0x34'
#define C_T1    C'0xE6,0xE8,0xEB'
#define C_T2    C'0xC9,0xCE,0xD6'
#define C_T3    C'0x9A,0xA1,0xAC'
#define C_T4    C'0x8A,0x91,0x9C'
#define C_BULL  C'0x4C,0xC3,0x8A'
#define C_BEAR  C'0xF0,0x65,0x6A'
#define C_WARN  C'0xF0,0xA7,0x42'
#define C_GOLD  C'0xF0,0xC2,0x4B'
#define C_BLUE  C'0x6A,0xA8,0xFF'

string CCY[8] = {"USD","EUR","GBP","JPY","AUD","NZD","CAD","CHF"};
string PN[28] = {"EURUSD","GBPUSD","AUDUSD","NZDUSD","USDCAD","USDCHF","USDJPY",
                 "EURGBP","EURAUD","EURNZD","EURCAD","EURCHF","EURJPY","GBPAUD","GBPNZD","GBPCAD",
                 "GBPCHF","GBPJPY","AUDNZD","AUDCAD","AUDCHF","AUDJPY","NZDCAD","NZDCHF","NZDJPY",
                 "CADCHF","CADJPY","CHFJPY"};

//==================================================================
//  ÉTAT DU PANNEAU
//==================================================================
double g_k = 1.0, g_dpiK = 1.0;
int    g_scaleAdj = 0;
int    g_px = 20, g_py = 420;
bool   g_horiz = false, g_collapsed = false;
bool   g_drag = false;
int    g_dx = 0, g_dy = 0;
int    g_W = 520, g_H = 300;
string g_used = "|";
// v1.04 : allègement (graphique plus fluide) — on ne renvoie à MT5 que ce qui a changé,
// et on ne parcourt que nos propres objets
CHashMap<string, string> g_sig;
string g_mine[];
bool   g_changed = false;

// vrai si l'objet doit être (re)réglé ; crée l'objet au besoin
bool Need(const string n, const ENUM_OBJECT type, const string sig)
  {
   Use(n);
   string old;
   bool exists = (ObjectFind(0, n) >= 0);
   if(exists && !g_sig.ContainsKey(n))
     {
      bool known = false;                       // v1.05 : objet trouvé mais pas encore suivi -> on le suit
      for(int i = ArraySize(g_mine) - 1; i >= 0 && !known; i--)
         known = (g_mine[i] == n);
      if(!known)
        {
         int k0 = ArraySize(g_mine);
         ArrayResize(g_mine, k0 + 1, 64);
         g_mine[k0] = n;
        }
     }
   if(!exists)
     {
      ObjectCreate(0, n, type, 0, 0, 0);
      ObjectSetInteger(0, n, OBJPROP_CORNER, CORNER_LEFT_UPPER);
      ObjectSetInteger(0, n, OBJPROP_SELECTABLE, false);
      ObjectSetInteger(0, n, OBJPROP_HIDDEN, true);
      ObjectSetInteger(0, n, OBJPROP_BACK, false);
      if(type == OBJ_RECTANGLE_LABEL)
         ObjectSetInteger(0, n, OBJPROP_BORDER_TYPE, BORDER_FLAT);
      if(type == OBJ_LABEL)
         ObjectSetInteger(0, n, OBJPROP_ANCHOR, ANCHOR_LEFT_UPPER);
      int k = ArraySize(g_mine);
      ArrayResize(g_mine, k + 1, 64);
      g_mine[k] = n;
      g_sig.Remove(n);
     }
   if(exists && g_sig.TryGetValue(n, old) && old == sig)
      return false;
   if(!g_sig.TrySetValue(n, sig))
      g_sig.Add(n, sig);
   g_changed = true;
   return true;
  }
int    g_spW = 3;

string CK(const string k) { return PFX + k + "_" + IntegerToString((long)ChartID()); }

//==================================================================
//  CE QUE DEVISES PUBLIE (lu, jamais recalculé)
//==================================================================
bool     d_ok = false;        // Devises répond (battement de moins de 30 s)
long     d_age = -1;          // âge du battement, en secondes
bool     d_open = true;
datetime d_lastq = 0;
int      d_wins[8], d_wk[8], d_mn[8], d_camp[8], d_risk[8], d_rank[8];
bool     d_fin[8];
double   d_avg[8], d_er1[8], d_er3[8], d_wkA[8], d_mnA[8];
// v1.01 · niveaux touchés par les paires (publiés par Devises v1.05) : [paire][0 jour · 1 majeur]
int      d_rxDir[28][2], d_rxLvl[28][2], d_rxTyp[28][2], d_rxAge[28][2];
// v1.02 · qualité du duel et régime (Devises v1.06)
int      d_dqAge = -1, d_dqRot = -1, d_dqScore = -1, d_dqBits = 0, d_dispTrend = 0;
double   d_dispRel = -1;
int      DQ_HOLD[6] = {50, 67, 79, 82, 93, 95};      // le duel tient 2 h (%) selon la qualité 0 à 5 (test 12 mois)
// v1.03 · entrée au plus proche (Devises v1.07) : 4 cases de la grille
int      d_eP[4], d_eSide[4], d_eSt[4], d_eLvl[4], d_eDg[4];
double   d_ePx[4], d_eDist[4], d_eS1[4], d_eS15[4];
string   ELV[17] = {"P", "R1", "S1", "R2", "S2", "R3", "S3", "Ouv", "H veille", "B veille", "Ouv sem",
                    "PWH", "PWL", "PMH", "PML", "Ouv mois", "Clôt mois"};
string   g_lastVerdict = "";
string   LVJ[9] = {"P", "R1", "S1", "R2", "S2", "H veille", "B veille", "Ouv", "Ouv sem"};
string   LVM[6] = {"PWH", "PWL", "PMH", "PML", "Ouv mois", "Clôt mois"};
bool     d_wkY = false, d_mnY = false;

// mémoire du dernier duel tenu (pour voir s'il casse)
int  g_hS = -1, g_hW = -1;
long g_hKey = -1;

double GV(const string k, const double def) { return GlobalVariableCheck(k) ? GlobalVariableGet(k) : def; }

void ReadDevises()
  {
   d_ok = false;
   d_age = -1;
   if(!GlobalVariableCheck("FAD_beat") || GV("FAD_ver", 0) < 107)
      return;
   d_age = (long)(TimeLocal() - (datetime)(long)GlobalVariableGet("FAD_beat"));
   if(d_age < 0 || d_age > 60)
      return;
   d_open = (GV("FAD_open", 1) > 0.5);
   d_lastq = (datetime)(long)GV("FAD_lastq", 0);
   d_wkY = (GV("FAD_wkYoung", 0) > 0.5);
   d_mnY = (GV("FAD_mnYoung", 0) > 0.5);
   for(int c = 0; c < 8; c++)
     {
      string b = "FAD_" + CCY[c] + "_";
      d_wins[c] = (int)GV(b + "wins", -1);
      d_wk[c] = (int)GV(b + "wk", -1);
      d_mn[c] = (int)GV(b + "mn", -1);
      d_camp[c] = (int)GV(b + "camp", 0);
      d_risk[c] = (int)GV(b + "risk", -1);
      d_fin[c] = (GV(b + "fin", 0) > 0.5);
      d_avg[c] = GV(b + "avg", 0);
      d_er1[c] = GV(b + "er1", -1);
      d_er3[c] = GV(b + "er3", -1);
      d_wkA[c] = GV(b + "wkAvg", 0);
      d_mnA[c] = GV(b + "mnAvg", 0);
     }
   for(int k = 0; k < 4; k++)
     {
      string eb = "FAD_E" + IntegerToString(k) + "_";
      d_eP[k] = (int)GV(eb + "p", -1);
      d_eSide[k] = (int)GV(eb + "side", 0);
      d_eSt[k] = (int)GV(eb + "st", 0);
      d_eLvl[k] = (int)GV(eb + "lvl", -1);
      d_eDg[k] = (int)GV(eb + "dg", 5);
      d_ePx[k] = GV(eb + "px", 0);
      d_eDist[k] = GV(eb + "dist", -1);
      d_eS1[k] = GV(eb + "s1", 0);
      d_eS15[k] = GV(eb + "s15", 0);
      if(d_eP[k] < -1 || d_eP[k] > 27 || d_eLvl[k] < -1 || d_eLvl[k] > 16)
         d_eSt[k] = 0;                                   // valeur hors bornes : ignorée
     }
   d_dqAge = (int)GV("FAD_dq_age", -1);
   d_dqRot = (int)GV("FAD_dq_rot", -1);
   d_dqScore = (int)GV("FAD_dq_score", -1);
   d_dqBits = (int)GV("FAD_dq_bits", 0);
   d_dispRel = GV("FAD_disp_rel", -1);
   d_dispTrend = (int)GV("FAD_disp_trend", 0);
   string ek[2] = {"j", "m"};
   for(int p = 0; p < 28; p++)
      for(int e = 0; e < 2; e++)
        {
         string pb = "FAD_PX" + IntegerToString(p) + "_" + ek[e];
         d_rxDir[p][e] = (int)GV(pb + "dir", 0);
         d_rxLvl[p][e] = (int)GV(pb + "lvl", -1);
         d_rxTyp[p][e] = (int)GV(pb + "typ", 0);
         d_rxAge[p][e] = (int)GV(pb + "age", -1);
        }
   // classement : vérifié avant usage (8 devises différentes, sinon on refuse de lire)
   bool seen[8];
   ArrayInitialize(seen, false);
   for(int k = 0; k < 8; k++)
     {
      int c = (int)GV("FAD_rank" + IntegerToString(k), -1);
      if(c < 0 || c > 7 || seen[c] || d_wins[c] < 0 || d_wins[c] > 7)
         return;
      seen[c] = true;
      d_rank[k] = c;
     }
   int sum = 0;
   for(int c = 0; c < 8; c++)
      sum += d_wins[c];
   if(sum > 28)                  // 28 paires = 28 duels au plus (une paire inchangée ne donne de victoire à personne)
      return;
   d_ok = true;
  }

//==================================================================
//  OUTILS
//==================================================================
int S(const double v) { return (int)MathRound(v * g_k); }
int F(const double pt) { return (int)MathMax(5, MathRound(pt * g_k)); }

int TW(const string t, const string font, const double pt)
  {
   if(t == "")
      return 0;
   uint w = 0, h = 0;
   TextSetFont(font, -F(pt) * 10);
   TextGetSize(t, w, h);
   return (int)MathCeil((double)w * g_dpiK / g_k);
  }

// largeur d'un morceau, espaces de fin compris (certaines versions ne les mesurent pas)
int BufW(const string s, const string font, const double pt)
  {
   int n = StringLen(s), m = 0;
   while(m < n && StringGetCharacter(s, n - 1 - m) == ' ')
      m++;
   return TW(StringSubstr(s, 0, n - m), font, pt) + m * g_spW;
  }

void Use(const string n) { g_used += n + "|"; }

void Lb(const string id, const int x, const int y, string txt, const color c, const string font, const double pt)
  {
   string n = PFX + id;
   if(txt == "")
      txt = " ";                                  // un texte vide s'afficherait « Label »
   if(StringLen(txt) > 62)
      txt = StringSubstr(txt, 0, 61) + "…";       // garde-fou : MT5 coupe à 63 caractères
   string sig = IntegerToString(g_px + S(x)) + "|" + IntegerToString(g_py + S(y)) + "|" + txt + "|" + font + "|" + IntegerToString(F(pt)) + "|" + IntegerToString(c);
   if(!Need(n, OBJ_LABEL, sig))
      return;
   ObjectSetInteger(0, n, OBJPROP_XDISTANCE, g_px + S(x));
   ObjectSetInteger(0, n, OBJPROP_YDISTANCE, g_py + S(y));
   ObjectSetString(0, n, OBJPROP_TEXT, txt);
   ObjectSetString(0, n, OBJPROP_FONT, font);
   ObjectSetInteger(0, n, OBJPROP_FONTSIZE, F(pt));
   ObjectSetInteger(0, n, OBJPROP_COLOR, c);
  }

void Bx(const string id, const int x, const int y, const int w, const int h, const color bg, const color bd)
  {
   string n = PFX + id;
   string sig = IntegerToString(g_px + S(x)) + "|" + IntegerToString(g_py + S(y)) + "|" + IntegerToString(S(w)) + "|" + IntegerToString(S(h)) + "|" + IntegerToString(bg) + "|" + IntegerToString(bd);
   if(!Need(n, OBJ_RECTANGLE_LABEL, sig))
      return;
   ObjectSetInteger(0, n, OBJPROP_XDISTANCE, g_px + S(x));
   ObjectSetInteger(0, n, OBJPROP_YDISTANCE, g_py + S(y));
   ObjectSetInteger(0, n, OBJPROP_XSIZE, MathMax(1, S(w)));
   ObjectSetInteger(0, n, OBJPROP_YSIZE, MathMax(1, S(h)));
   ObjectSetInteger(0, n, OBJPROP_BGCOLOR, bg);
   ObjectSetInteger(0, n, OBJPROP_COLOR, bd);
  }

void Bt(const string id, const int x, const int y, const int w, const int h, const string txt)
  {
   string n = PFX + id;
   string sig = IntegerToString(g_px + S(x)) + "|" + IntegerToString(g_py + S(y)) + "|" + IntegerToString(S(w)) + "|" + IntegerToString(S(h)) + "|" + txt;
   if(!Need(n, OBJ_BUTTON, sig))
      return;
   ObjectSetInteger(0, n, OBJPROP_XDISTANCE, g_px + S(x));
   ObjectSetInteger(0, n, OBJPROP_YDISTANCE, g_py + S(y));
   ObjectSetInteger(0, n, OBJPROP_XSIZE, S(w));
   ObjectSetInteger(0, n, OBJPROP_YSIZE, S(h));
   ObjectSetString(0, n, OBJPROP_TEXT, txt);
   ObjectSetString(0, n, OBJPROP_FONT, FONTB);
   ObjectSetInteger(0, n, OBJPROP_FONTSIZE, F(7));
   ObjectSetInteger(0, n, OBJPROP_BGCOLOR, C_CTL);
   ObjectSetInteger(0, n, OBJPROP_COLOR, C_T1);
   ObjectSetInteger(0, n, OBJPROP_BORDER_COLOR, C_LINE);
   ObjectSetInteger(0, n, OBJPROP_STATE, false);
  }

// retire les objets du panneau qui n'ont pas servi à ce dessin
void Sweep()
  {
   int k = 0, n = ArraySize(g_mine);
   for(int i = 0; i < n; i++)
     {
      if(StringFind(g_used, "|" + g_mine[i] + "|") < 0)
        {
         ObjectDelete(0, g_mine[i]);
         g_sig.Remove(g_mine[i]);
         g_changed = true;
         continue;
        }
      g_mine[k++] = g_mine[i];
     }
   ArrayResize(g_mine, k, 64);
  }

void ForgetAll()
  {
   ObjectsDeleteAll(0, PFX);
   ArrayResize(g_mine, 0);
   g_sig.Clear();
  }

color CodeCol(const ushort ch)
  {
   switch(ch)
     {
      case 'g': return C_BULL;
      case 'r': return C_BEAR;
      case 'o': return C_WARN;
      case 'y': return C_GOLD;
      case 'b': return C_BLUE;
      case '2': return C_T2;
      case '3': return C_T3;
      case '4': return C_T4;
     }
   return C_T1;
  }

// texte riche : « {g}AUD 7/7{0} · {r}EUR 0/7 » = couleurs par morceaux, coupé aux mots, sur plusieurs lignes.
// renvoie la hauteur utilisée.
int Rich(const string idb, const int x, const int y, const int maxW, const string rich, const color base,
         const string font, const double pt, const int lh)
  {
   // 1. morceaux de couleur
   string rt[];
   color  rc[];
   int nr = 0;
   color cur = base;
   string acc = "";
   int L = StringLen(rich);
   for(int i = 0; i < L; i++)
     {
      ushort ch = StringGetCharacter(rich, i);
      if(ch == '{' && i + 2 < L && StringGetCharacter(rich, i + 2) == '}')
        {
         if(acc != "")
           {
            ArrayResize(rt, nr + 1);
            ArrayResize(rc, nr + 1);
            rt[nr] = acc;
            rc[nr] = cur;
            nr++;
            acc = "";
           }
         ushort cd = StringGetCharacter(rich, i + 1);
         if(cd == 'n')                              // {n} = retour à la ligne
           {
            ArrayResize(rt, nr + 1);
            ArrayResize(rc, nr + 1);
            rt[nr] = "\n";
            rc[nr] = cur;
            nr++;
           }
         else
            cur = (cd == '0') ? base : CodeCol(cd);
         i += 2;
         continue;
        }
      acc += ShortToString(ch);
     }
   if(acc != "")
     {
      ArrayResize(rt, nr + 1);
      ArrayResize(rc, nr + 1);
      rt[nr] = acc;
      rc[nr] = cur;
      nr++;
     }
   // 2. pose des mots
   int cx = x, cy = y, bx = x, k = 0;
   string buf = "";
   for(int r = 0; r < nr; r++)
     {
      string t = rt[r];
      if(t == "\n")
        {
         cy += lh;
         cx = x;
         bx = x;
         continue;
        }
      int n = StringLen(t), p = 0;
      while(p < n)
        {
         int q = p, lead = 0;
         while(q < n && StringGetCharacter(t, q) == ' ')
           {
            q++;
            lead++;
           }
         int ws = q;
         while(q < n && StringGetCharacter(t, q) != ' ')
            q++;
         string word = StringSubstr(t, ws, q - ws);
         string tok = StringSubstr(t, p, q - p);
         p = q;
         bool lineStart = (buf == "" && cx == x);
         if(word == "")
           {
            if(buf == "")
               cx += lineStart ? 0 : lead * g_spW;
            else
               buf += tok;
            continue;
           }
         int curX = (buf == "") ? cx : bx + BufW(buf, font, pt);
         int addW = (lineStart ? 0 : lead * g_spW) + TW(word, font, pt);
         if(!lineStart && curX + addW > x + maxW)
           {
            if(buf != "")
               Lb(idb + "_" + IntegerToString(k++), bx, cy, buf, rc[r], font, pt);
            buf = "";
            cy += lh;
            cx = x;
            bx = x;
            buf = word;
           }
         else if(buf == "")
           {
            bx = cx + (lineStart ? 0 : lead * g_spW);
            buf = word;
           }
         else
            buf += tok;
         if(StringLen(buf) > 50)
           {
            Lb(idb + "_" + IntegerToString(k++), bx, cy, buf, rc[r], font, pt);
            cx = bx + BufW(buf, font, pt);
            bx = cx;
            buf = "";
           }
        }
      if(buf != "")
        {
         Lb(idb + "_" + IntegerToString(k++), bx, cy, buf, rc[r], font, pt);
         cx = bx + BufW(buf, font, pt);
         bx = cx;
         buf = "";
        }
     }
   return cy - y + lh;
  }

string Wn(const int v) { return (v < 0) ? "—" : IntegerToString(v) + "/7"; }
string WCode(const int v) { return (v < 0) ? "{4}" : (v >= 6 ? "{g}" : (v <= 1 ? "{r}" : "{2}")); }
string RiskTxt(const int r) { return (r < 0) ? "{4}—{0}" : ((r >= 26) ? "{r}" : (r >= 20 ? "{o}" : "{g}")) + IntegerToString(r) + " %{0}"; }

// paire et sens d'une combinaison forte × faible
string PairOf(const int s, const int w, string &sens)
  {
   for(int p = 0; p < 28; p++)
     {
      string b = StringSubstr(PN[p], 0, 3), q = StringSubstr(PN[p], 3, 3);
      if(b == CCY[s] && q == CCY[w])
        {
         sens = "achat";
         return PN[p];
        }
      if(b == CCY[w] && q == CCY[s])
        {
         sens = "vente";
         return PN[p];
        }
     }
   sens = "";
   return "";
  }

// heure du Bénin et séance (heure d'hiver)
string Session(datetime &bn)
  {
   bn = TimeGMT() + 3600;
   MqlDateTime t;
   TimeToStruct(bn, t);
   double h = t.hour + t.min / 60.0;
   if(t.day_of_week == 6 || (t.day_of_week == 0 && h < 23) || (t.day_of_week == 5 && h >= 23))
      return "week-end";
   if(h >= 22.5 || h < 1)
      return "rollover";
   if(h < 9)
      return "Tokyo";
   if(h < 14)
      return (h >= 12 && h < 13.5) ? "Londres (creux)" : "Londres";
   if(h < 18)
      return "Londres + New York";
   if(h < 20)
      return "New York";
   return "fin de New York";
  }

//==================================================================
//  LECTURE : verdict et lignes
//==================================================================
#define V_NODATA 0
#define V_CLOSED 1
#define V_BREAK  2
#define V_PRUD   3
#define V_HELD   4
#define V_WAIT   5

int    r_v = V_NODATA;
string r_word = "", r_sent = "", r_grid1 = "";
color  r_col = C_T3;
string r_sv = "", r_duel = "", r_grid = "", r_wk = "", r_mn = "", r_todo = "", r_lv = "", r_dq = "", r_rg = "", r_en = "";
int    r_enK = -1;                     // case de la grille dont la paire est SUR son niveau (-1 = aucune)
string r_alert[3];
int    r_nAlert = 0;
string r_note = "";

void AddAlert(const string s)
  {
   if(r_nAlert < 3)
      r_alert[r_nAlert++] = s;
  }

// accord du duel de la journée avec la semaine / le mois : +1 d'accord, -1 contre, 0 neutre
int Agree(const int ws, const int ww)
  {
   if(ws < 0 || ww < 0)
      return 0;
   if(ws >= 5 && ww <= 2)
      return 1;
   if(ws <= 2 || ww >= 5)
      return -1;
   return 0;
  }

string AgreeTxt(const int a) { return (a > 0) ? "{g}d'accord avec le jour{0}" : (a < 0 ? "{r}contre le jour{0}" : "{2}neutre{0}"); }

// n°1 et dernier d'un classement (x/7 puis variation moyenne)
void TopBot(const int &w[], const double &a[], int &top, int &bot)
  {
   top = -1;
   bot = -1;
   for(int c = 0; c < 8; c++)
     {
      if(w[c] < 0)
         continue;
      if(top < 0 || w[c] > w[top] || (w[c] == w[top] && a[c] > a[top]))
         top = c;
      if(bot < 0 || w[c] < w[bot] || (w[c] == w[bot] && a[c] < a[bot]))
         bot = c;
     }
  }

string RankTxt(const string lab, const int &w[], const double &a[])
  {
   int t, b;
   TopBot(w, a, t, b);
   if(t < 0 || b < 0)
      return "";
   return "{n}{3}n°1 " + lab + "{0} " + WCode(w[t]) + CCY[t] + " " + Wn(w[t]) + "{0} · {3}dernier{0} " + WCode(w[b]) + CCY[b] + " " + Wn(w[b]) + "{0}";
  }

// niveaux importants touchés dans les 2 dernières heures par les paires de la forte et de la faible
string LevelsTxt(const int s1, const int w1)
  {
   string it[];
   int    pr[];
   int n = 0;
   for(int p = 0; p < 28; p++)
     {
      string b = StringSubstr(PN[p], 0, 3), q = StringSubstr(PN[p], 3, 3);
      int c = -1;
      if(b == CCY[s1] || q == CCY[s1])
         c = s1;
      else if(b == CCY[w1] || q == CCY[w1])
         c = w1;
      if(c < 0)
         continue;
      int e = (d_rxAge[p][1] >= 0 && d_rxLvl[p][1] >= 0 && d_rxLvl[p][1] < 6) ? 1 : 0;   // un niveau majeur passe avant
      if(d_rxAge[p][e] < 0 || d_rxDir[p][e] == 0 || d_rxLvl[p][e] < 0)
         continue;
      if(e == 0 && d_rxLvl[p][0] >= 9)
         continue;
      string nm = (e == 1) ? LVM[d_rxLvl[p][1]] + " (majeur)" : LVJ[d_rxLvl[p][0]];
      int mv = d_rxDir[p][e] * ((b == CCY[c]) ? 1 : -1);          // +1 la devise monte, -1 elle baisse
      bool with = (c == s1) ? (mv > 0) : (mv < 0);                 // dans le sens du duel ?
      string t = (with ? "{g}" : "{r}") + PN[p] + (d_rxTyp[p][e] == 1 ? " rejette " : " casse ") + nm + "{0} → " + CCY[c]
                 + (mv > 0 ? " monte" : " baisse") + " {4}(" + IntegerToString(d_rxAge[p][e]) + " min){0}";
      ArrayResize(it, n + 1);
      ArrayResize(pr, n + 1);
      it[n] = t;
      pr[n] = (e == 1 ? 0 : 1000) + d_rxAge[p][e];                 // majeurs d'abord, puis les plus récents
      n++;
     }
   if(n == 0)
      return "{4}aucun niveau touché dans les 2 dernières heures{0}";
   for(int i = 0; i < n; i++)
      for(int j = i + 1; j < n; j++)
         if(pr[j] < pr[i])
           {
            int tp = pr[i];
            pr[i] = pr[j];
            pr[j] = tp;
            string ts = it[i];
            it[i] = it[j];
            it[j] = ts;
           }
   string out = "";
   for(int i = 0; i < n && i < 3; i++)
      out += (i > 0 ? "{n}" : "") + it[i];
   return out;
  }

string AgeTxt(const int m)
  {
   if(m < 0)
      return "—";
   if(m >= 720)
      return "plus de 12 h";
   if(m < 60)
      return IntegerToString(m) + " min";
   return IntegerToString(m / 60) + " h " + StringFormat("%02d", m % 60);
  }

// v1.06 · lecture des devises publiée par l'Analyste 2.14 (sens, niveaux, familles)
string SV_ORD[8] = {"EUR","GBP","AUD","NZD","USD","CAD","CHF","JPY"};   // ordre des masques de l'Analyste
bool SvOk() { return GlobalVariableCheck("FAA_sv_time") && (TimeCurrent() - (datetime)GlobalVariableGet("FAA_sv_time")) <= 900; }
double SvGet(const int c, const string k) { string n = "FAA_sv_" + CCY[c] + "_" + k; return GlobalVariableCheck(n) ? GlobalVariableGet(n) : 0; }
int SvRead(const int c) { return SvOk() ? (int)SvGet(c, "read") : -2; }
string SvWord(const int r)
  {
   switch(r)
     {
      case 0: return "{g}TENDANCE{0}";
      case 1: return "{o}CORRECTION{0}";
      case 2: return "{o}CORR. PROFONDE{0}";
      case 3: return "{r}RETOURNEMENT{0}";
      case 4: return "{4}sans élan{0}";
      case 5: return "{4}flou{0}";
      case 6: return "{o}CORRECTION DE LA VEILLE{0}";
     }
   return "{4}—{0}";
  }
string SvMask(const int m)
  {
   string t = "";
   for(int k = 0; k < 8; k++)
      if((m & (1 << k)) != 0)
         t += (t == "" ? "" : " ") + SV_ORD[k];
   return t;
  }
string SvLine(const int c)
  {
   int r = SvRead(c);
   if(r == -2)
      return "";
   string t = CCY[c] + " " + SvWord(r);
   if(r >= 0 && r <= 3)
      t += " " + IntegerToString((int)MathRound(SvGet(c, "ratio"))) + " %";
   string re = SvMask((int)SvGet(c, "re"));
   t += (re != "") ? " · contre son sens face à " + re : " · tient partout";
   return t;
  }

//==================================================================
//  OUTILS (repris du Trader)
//==================================================================
string g_sym[28];
double g_atr[28];
datetime g_atrT[28];
double g_adr[28];
datetime g_adrT[28];

string Resolve(const string name)
  {
   string s = InpPrefix + name + InpSuffix;
   if(SymbolSelect(s, true))
      return s;
   int tot = SymbolsTotal(false);
   for(int i = 0; i < tot; i++)
     {
      string x = SymbolName(i, false);
      if(StringFind(x, name) >= 0 && SymbolSelect(x, true))
         return x;
     }
   return "";
  }

int CIdx(const string c)
  {
   for(int i = 0; i < 8; i++)
      if(CCY[i] == c)
         return i;
   return -1;
  }

// paire forte × faible : index dans PN et sens (+1 achat si la forte est en base)
int PIdx(const int s, const int w, int &side)
  {
   side = 0;
   for(int p = 0; p < 28; p++)
     {
      string b = StringSubstr(PN[p], 0, 3), q = StringSubstr(PN[p], 3, 3);
      if(b == CCY[s] && q == CCY[w])
        {
         side = 1;
         return p;
        }
      if(b == CCY[w] && q == CCY[s])
        {
         side = -1;
         return p;
        }
     }
   return -1;
  }

double AtrM15(const int p)
  {
   if(g_sym[p] == "")
      return 0;
   datetime t = iTime(g_sym[p], PERIOD_M15, 0);
   if(t == g_atrT[p] && g_atr[p] > 0)
      return g_atr[p];
   MqlRates r[];
   int n = CopyRates(g_sym[p], PERIOD_M15, 1, 15, r);
   if(n < 5)
      return g_atr[p];
   double s = 0;
   for(int i = 1; i < n; i++)
      s += MathMax(r[i].high - r[i].low, MathMax(MathAbs(r[i].high - r[i - 1].close), MathAbs(r[i].low - r[i - 1].close)));
   g_atr[p] = s / (n - 1);
   g_atrT[p] = t;
   return g_atr[p];
  }

double Adr20(const int p)
  {
   if(g_sym[p] == "")
      return 0;
   datetime t = iTime(g_sym[p], PERIOD_D1, 0);
   if(t == g_adrT[p] && g_adr[p] > 0)
      return g_adr[p];
   MqlRates d[];
   int n = CopyRates(g_sym[p], PERIOD_D1, 1, 20, d);
   if(n < 5)
      return g_adr[p];
   double s = 0;
   for(int i = 0; i < n; i++)
      s += d[i].high - d[i].low;
   g_adr[p] = s / n;
   g_adrT[p] = t;
   return g_adr[p];
  }

// zones de décision d'une paire (mêmes niveaux que les zones vertes de l'Analyste), triées du bas vers le haut
int Zones(const int p, double &L[], string &N[])
  {
   ArrayResize(L, 0);
   ArrayResize(N, 0);
   if(g_sym[p] == "")
      return 0;
   FALSet fs;
   FAL_Get(g_sym[p], fs);
   double v[13];
   string nm[13] = {"P", "R1", "S1", "R2", "S2", "R3", "S3", "H veille", "B veille", "Ouv sem", "PWH", "PWL", "Ouv mois"};
   ArrayInitialize(v, 0);
   if(fs.dayOk)
     {
      v[0] = fs.P;
      v[1] = fs.R1;
      v[2] = fs.S1;
      v[3] = fs.R2;
      v[4] = fs.S2;
      v[5] = fs.R3;
      v[6] = fs.S3;
      v[7] = fs.HV;
      v[8] = fs.BV;
     }
   if(fs.weekOk)
     {
      v[9] = fs.OuvSem;
      v[10] = fs.PWH;
      v[11] = fs.PWL;
     }
   if(fs.monthOk)
      v[12] = fs.OuvMois;
   int k = 0;
   for(int i = 0; i < 13; i++)
     {
      if(!FAL_Valid(v[i]))
         continue;
      ArrayResize(L, k + 1);
      ArrayResize(N, k + 1);
      int j = k;
      while(j > 0 && L[j - 1] > v[i])
        {
         L[j] = L[j - 1];
         N[j] = N[j - 1];
         j--;
        }
      L[j] = v[i];
      N[j] = nm[i];
      k++;
     }
   return k;
  }

// leaders : combien de paires de la devise c sont sur une zone majeure dans son sens (R1, R2, H veille, PWH… ou l'inverse)
int LeadersOnZone(const int c, const int dir, string &names)
  {
   names = "";
   int n = 0;
   for(int p = 0; p < 28; p++)
     {
      string b = StringSubstr(PN[p], 0, 3), q = StringSubstr(PN[p], 3, 3);
      if((b != CCY[c] && q != CCY[c]) || g_sym[p] == "")
         continue;
      int pd = ((b == CCY[c]) ? 1 : -1) * dir;          // +1 : la paire doit monter
      double a = AtrM15(p), bid = SymbolInfoDouble(g_sym[p], SYMBOL_BID);
      if(a <= 0 || bid <= 0)
         continue;
      FALSet fs;
      FAL_Get(g_sym[p], fs);
      if(!fs.dayOk)
         continue;
      double lv[4];
      string ln[4];
      if(pd > 0)
        {
         lv[0] = fs.R1; ln[0] = "R1";
         lv[1] = fs.R2; ln[1] = "R2";
         lv[2] = fs.HV; ln[2] = "H veille";
         lv[3] = fs.PWH; ln[3] = "PWH";
        }
      else
        {
         lv[0] = fs.S1; ln[0] = "S1";
         lv[1] = fs.S2; ln[1] = "S2";
         lv[2] = fs.BV; ln[2] = "B veille";
         lv[3] = fs.PWL; ln[3] = "PWL";
        }
      for(int k = 0; k < 4; k++)
        {
         if(!FAL_Valid(lv[k]) || MathAbs(bid - lv[k]) > InpZoneAtr * a)
            continue;
         n++;
         if(n <= 3)
            names += (names == "" ? "" : ", ") + PN[p] + " sur " + ln[k];
         break;
        }
     }
   return n;
  }

// bit d'une devise dans les masques de l'Analyste (ordre EUR GBP AUD NZD USD CAD CHF JPY)
int SvBit(const int c)
  {
   for(int k = 0; k < 8; k++)
      if(SV_ORD[k] == CCY[c])
         return (1 << k);
   return 0;
  }

string ReadPlain(const int r)
  {
   switch(r)
     {
      case 0: return "en tendance";
      case 1: return "en correction";
      case 2: return "en correction profonde";
      case 3: return "en retournement";
      case 4: return "sans élan";
      case 6: return "en correction de la veille";
     }
   return "sans lecture";
  }

// une devise lue comme un trader : son sens, son état, contre qui elle avance ou cède
string LectTxt(const int c)
  {
   if(!SvOk())
      return CCY[c] + " {4}(lecture de l'Analyste absente){0}";
   int sv = (int)SvGet(c, "sens"), r = (int)SvGet(c, "read");
   int yr = (int)GV("FAD_" + CCY[c] + "_yr", 0);
   string t = "{b}" + ((yr == 1 || yr == 8) ? "(" + CCY[c] + ")" : CCY[c]) + "{0} " + ((yr == 1 || yr == 8) ? "{4}" + (yr == 1 ? "1re" : "8e") + " hier{0} " : "") + (sv > 0 ? "acheteuse" : (sv < 0 ? "vendeuse" : "à plat")) + " " + Wn(d_wins[c]) + " · " + SvWord(r);
   if(r >= 0 && r <= 3)
      t += " " + IntegerToString((int)MathRound(SvGet(c, "ratio"))) + " %";
   string av = SvMask((int)SvGet(c, "av")), ti = SvMask((int)SvGet(c, "ti")), re = SvMask((int)SvGet(c, "re"));
   if(av != "")
      t += " · {g}dans son sens : " + av + "{0}";
   if(ti != "")
      t += " · tient " + ti;
   if(re != "")
      t += " · {r}cède : " + re + "{0}";
   return t;
  }

//==================================================================
//  TRADER LEARNING v1.00 · LE COACH
//  Il lit les outils et parle comme quelqu'un assis à côté de Bil :
//  des phrases, la raison en clair, ce qu'il faut attendre, les prix
//  des zones. Aucune statistique à interpréter.
//  Règles appliquées (Cahier de coach) : 1 leaders sur zone majeure ·
//  2 la dernière au duel d'abord · 3 la zone, puis le rejet · 4 duel
//  cassé n'est pas tendance cassée · 5 FOMO · 7 le fond avant le rang
//  du jour · 8 pas de zone majeure juste devant · 9 retest dans le sens
//  du fond · 10 la case qui a de la place (au moins 1:1).
//==================================================================
#define T_NODATA 0
#define T_CLOSED 1
#define T_OPP    2
#define T_ORDER  3
#define T_WAIT   4
#define T_NONE   5
#define T_HOLD   6
#define T_PROT   7
#define T_PISTE  8

int    t_v = T_NODATA;
string t_word = "", t_pairTag = "", t_sum = "", t_see = "", t_why = "", t_dec = "", t_pos = "";
color  t_col = C_T3;
string g_lastWord = "";

// --- phrases ---------------------------------------------------------
string Add(const string a, const string b) { return (a == "") ? b : (b == "" ? a : a + "{n}" + b); }
string SideWord(const int side) { return (side > 0) ? "achat" : "vente"; }
string SideVerb(const int side) { return (side > 0) ? "Achète" : "Vends"; }

// le fond d'une devise : +1 forte, -1 faible, 0 sans direction (le mois, ou la semaine en début de mois)
int FondDir(const int c)
  {
   if(!d_mnY && d_mn[c] >= 0)
      return (d_mn[c] >= 5) ? 1 : (d_mn[c] <= 2 ? -1 : 0);
   if(!d_wkY && d_wk[c] >= 0)
      return (d_wk[c] >= 5) ? 1 : (d_wk[c] <= 2 ? -1 : 0);
   return 0;
  }
string FondPer() { return !d_mnY ? "depuis le début du mois" : (!d_wkY ? "depuis le début de la semaine" : ""); }
int    YRank(const int c) { return (int)GV("FAD_" + CCY[c] + "_yr", 0); }

// la devise va-t-elle contre son fond ? (forte aujourd'hui mais faible sur le mois, ou l'inverse)
bool AgainstFond(const int c, const bool strongToday)
  {
   int f = FondDir(c);
   return strongToday ? (f < 0) : (f > 0);
  }

string FondSentence(const int c, const bool strongToday, const bool onlyWarn)
  {
   string per = FondPer();
   if(per == "")
      return "";
   int f = FondDir(c), yr = YRank(c);
   if(strongToday && f < 0)
      return "{o}Attention{0} : le " + CCY[c] + " monte aujourd'hui alors qu'il baisse " + per
             + (yr == 8 ? " (il était dernier hier)" : "") + ". Ça peut n'être qu'une correction : vérifie avant de le prendre comme fort.";
   if(!strongToday && f > 0)
      return "{o}Attention{0} : le " + CCY[c] + " baisse aujourd'hui alors qu'il monte " + per
             + (yr == 1 ? " (il était premier hier)" : "") + ". Ça peut n'être qu'une correction : vérifie avant de le prendre comme faible.";
   if(onlyWarn)
      return "";
   if(strongToday && f > 0)
      return "Le " + CCY[c] + " est aussi fort " + per + " : le jour suit le fond.";
   if(!strongToday && f < 0)
      return "Le " + CCY[c] + " est aussi faible " + per + " : le jour suit le fond.";
   return "";
  }

// l'état d'une devise dit avec des mots (lecture de l'Analyste)
string StateSentence(const int c, const bool strongToday)
  {
   if(!SvOk())
      return "";
   int r = (int)SvGet(c, "read");
   string re = SvMask((int)SvGet(c, "re"));
   string k = CCY[c];
   switch(r)
     {
      case 1: return "Le " + k + " corrige un peu" + (re != "" ? " (il recule face à " + re + ")" : "") + " : rien d'inquiétant tant qu'il tient ses zones.";
      case 2: return "{o}Le " + k + " corrige fort{0}" + (re != "" ? " (il recule face à " + re + ")" : "") + " : on ne le prend pas tant qu'il ne se reprend pas.";
      case 3: return "{r}Le " + k + " se retourne{0}" + (re != "" ? " : il recule face à " + re : "") + ". Il n'est plus " + (strongToday ? "fort" : "faible") + " pour l'instant.";
      case 4: return "Le " + k + " n'a plus d'élan : il ne pousse plus.";
     }
   return "";
  }

// --- une case de la grille ---------------------------------------------
struct TCand
  {
   string cell;
   int    s, w, p, side;
   bool   ok;               // la case est propre (duel, lecture, fond)
   string why;              // pourquoi elle est écartée, en clair
   // le plan de la paire
   bool   planOk;
   int    on, ent;          // zone sur laquelle est le prix / zone d'entrée devant lui
   double px, a, entry, sl, tp, ext, ratio;
   string zN, slN, tpN;
   double zPx;
   bool   room;             // au moins 1:1 jusqu'à la zone suivante et pas étirée
   string noRoom;           // pourquoi il n'y a pas de place
  };

bool IsMajor(const string n)
  {
   return (n == "PWH" || n == "PWL" || n == "Ouv mois" || n == "H veille" || n == "B veille" || n == "Ouv sem" || n == "R2" || n == "S2");
  }

void Candidate(TCand &C, const string cell, const int s, const int w)
  {
   C.cell = cell;
   C.s = s;
   C.w = w;
   C.p = PIdx(s, w, C.side);
   C.ok = (C.p >= 0 && g_sym[C.p] != "");
   C.why = "";
   C.planOk = false;
   C.room = false;
   C.noRoom = "";
   if(!C.ok)
     {
      C.why = "paire introuvable chez le courtier";
      return;
     }
   if(d_wins[s] < 5 || d_wins[w] > 2)
     {
      C.ok = false;
      C.why = "le duel n'est pas net entre le " + CCY[s] + " et le " + CCY[w];
      return;
     }
   // v1.01 : le fond (règle 7) n'écarte plus une paire : c'est une remarque « attention », dite à part
   if(!SvOk())
      return;
   int rs = (int)SvGet(s, "read"), rw = (int)SvGet(w, "read");
   int reS = (int)SvGet(s, "re"), reW = (int)SvGet(w, "re");
   if((reS & SvBit(w)) != 0)
     {
      C.ok = false;
      C.why = "le " + CCY[s] + " recule justement face au " + CCY[w];
      return;
     }
   if((reW & SvBit(s)) != 0)
     {
      C.ok = false;
      C.why = "le " + CCY[w] + " remonte justement face au " + CCY[s];
      return;
     }
   if(rs == 3 || rw == 3)
     {
      C.ok = false;
      C.why = "le " + (rs == 3 ? CCY[s] : CCY[w]) + " se retourne";
      return;
     }
   if(rs == 2 || rw == 2)
     {
      C.ok = false;
      C.why = "le " + (rs == 2 ? CCY[s] : CCY[w]) + " corrige trop fort";
      return;
     }
  }

string Px(const int p, const double v) { return DoubleToString(v, (int)SymbolInfoInteger(g_sym[p], SYMBOL_DIGITS)); }

// zones, stop, objectif et place restante d'une paire (règles 3, 8 et 10)
void PlanOf(TCand &C)
  {
   C.planOk = false;
   int p = C.p;
   if(p < 0)
      return;
   C.a = AtrM15(p);
   MqlTick tk;
   if(C.a <= 0 || !SymbolInfoTick(g_sym[p], tk) || tk.bid <= 0)
      return;
   C.px = (C.side > 0) ? tk.ask : tk.bid;
   double L[];
   string N[];
   int nz = Zones(p, L, N);
   FALSet fs;
   FAL_Get(g_sym[p], fs);
   double adr = Adr20(p);
   C.ext = (fs.dayOk && adr > 0) ? C.side * (C.px - fs.Ouv) / adr : 0;
   C.on = -1;
   C.ent = -1;
   for(int i = 0; i < nz; i++)
      if(MathAbs(C.px - L[i]) <= InpZoneAtr * C.a)
         C.on = i;
   if(C.side > 0)
     {
      for(int i = nz - 1; i >= 0; i--)
         if(L[i] < C.px && i != C.on)
           {
            C.ent = i;
            break;
           }
     }
   else
     {
      for(int i = 0; i < nz; i++)
         if(L[i] > C.px && i != C.on)
           {
            C.ent = i;
            break;
           }
     }
   int z = (C.on >= 0) ? C.on : C.ent;
   if(z < 0)
      return;
   C.zN = N[z];
   C.zPx = L[z];
   C.entry = (C.on >= 0) ? C.px : L[z];
   C.sl = 0;
   C.tp = 0;
   C.slN = "";
   C.tpN = "";
   if(C.side > 0)
     {
      for(int i = z - 1; i >= 0; i--)
         if(C.entry - L[i] >= 0.5 * C.a)
           {
            C.sl = L[i] - InpZoneAtr * C.a;
            C.slN = "derrière " + N[i];
            break;
           }
      for(int i = z + 1; i < nz; i++)
         if(L[i] - C.entry >= 0.3 * C.a)
           {
            C.tp = L[i];
            C.tpN = N[i];
            break;
           }
     }
   else
     {
      for(int i = z + 1; i < nz; i++)
         if(L[i] - C.entry >= 0.5 * C.a)
           {
            C.sl = L[i] + InpZoneAtr * C.a;
            C.slN = "derrière " + N[i];
            break;
           }
      for(int i = z - 1; i >= 0; i--)
         if(C.entry - L[i] >= 0.3 * C.a)
           {
            C.tp = L[i];
            C.tpN = N[i];
            break;
           }
     }
   if(C.sl == 0)
     {
      C.sl = C.entry - C.side * (InpZoneAtr + 1.0) * C.a;
      C.slN = "un peu derrière la zone";
     }
   double risk = MathAbs(C.entry - C.sl);
   if(C.tp == 0)
     {
      C.tp = C.entry + C.side * risk;          // aucune zone devant : objectif 1:1
      C.tpN = "1:1, aucune zone devant";
     }
   C.ratio = (risk > 0) ? MathAbs(C.tp - C.entry) / risk : 0;
   C.planOk = true;
   // règle 10 : la place
   C.room = true;
   if(C.ext > 1.0)
     {
      C.room = false;
      C.noRoom = "il est déjà parti trop loin depuis l'ouverture";
     }
   else if(C.ratio < 1.0)
     {
      C.room = false;
      // règle 8 : une zone majeure juste devant
      C.noRoom = IsMajor(C.tpN) ? C.tpN + " est juste devant : attends qu'il casse puis se reteste"
                                 : "jusqu'à " + C.tpN + " il n'y a pas la place pour un 1:1";
     }
  }

string PlanTxt(const TCand &C)
  {
   return "Stop " + C.slN + " (" + Px(C.p, C.sl) + "), objectif " + C.tpN + " (" + Px(C.p, C.tp) + ").";
  }

// règle 9 : une piste dans le sens du fond quand le duel du jour ne désigne rien de propre
bool FondPiste(TCand &FD)
  {
   int bs = -1, bw = -1;
   for(int c = 0; c < 8; c++)
     {
      if(FondDir(c) > 0 && d_avg[c] > 0 && (bs < 0 || d_mn[c] > d_mn[bs] || (d_mn[c] == d_mn[bs] && d_avg[c] > d_avg[bs])))
         bs = c;
      if(FondDir(c) < 0 && d_avg[c] < 0 && (bw < 0 || d_mn[c] < d_mn[bw] || (d_mn[c] == d_mn[bw] && d_avg[c] < d_avg[bw])))
         bw = c;
     }
   if(bs < 0 || bw < 0 || bs == bw)
      return false;
   FD.cell = "fond";
   FD.s = bs;
   FD.w = bw;
   FD.p = PIdx(bs, bw, FD.side);
   if(FD.p < 0 || g_sym[FD.p] == "")
      return false;
   if(SvOk())
     {
      int rs = (int)SvGet(bs, "read"), rw = (int)SvGet(bw, "read");
      if(rs == 3 || rw == 3 || rs == 2 || rw == 2)
         return false;
      if(((int)SvGet(bs, "re") & SvBit(bw)) != 0 || ((int)SvGet(bw, "re") & SvBit(bs)) != 0)
         return false;
     }
   FD.ok = true;
   PlanOf(FD);
   return FD.planOk && FD.room;
  }

//==================================================================
//  LE RAISONNEMENT
//==================================================================
void DecideOn(TCand &K, const int ldr, const int nPos);
void ChartPair(const int cp, TCand &Cg[], const int ch, const bool held, const int nPos);

void Think()
  {
   t_v = T_NODATA;
   t_word = "";
   t_col = C_T3;
   t_sum = "";
   t_see = "";
   t_why = "";
   t_dec = "";
   t_pos = "";
   t_pairTag = "";
   ReadDevises();
   if(!d_ok)
     {
      t_word = "PAS DE DONNÉES";
      t_sum = "Je n'entends pas l'indicateur Devises : je ne peux pas lire le marché.";
      t_dec = "Lance ou relance Devises sur un graphique.";
      return;
     }
   int s1 = d_rank[0], s2 = d_rank[1], w1 = d_rank[7], w2 = d_rank[6];
   bool held = (d_wins[s1] >= 6 && d_wins[w1] <= 1);

   // 1. ce que je vois
   if(held)
      t_see = "Le {g}" + CCY[s1] + "{0} mène la séance et le {r}" + CCY[w1] + "{0} ferme la marche. Derrière eux : le " + CCY[s2] + " côté fort, le " + CCY[w2] + " côté faible.";
   else
      t_see = "Personne ne domine vraiment : le " + CCY[s1] + " est devant et le " + CCY[w1] + " derrière, mais l'écart n'est pas net.";
   t_see = Add(t_see, FondSentence(s1, true, false));
   t_see = Add(t_see, FondSentence(w1, false, false));
   t_see = Add(t_see, FondSentence(s2, true, true));
   t_see = Add(t_see, FondSentence(w2, false, true));
   t_see = Add(t_see, StateSentence(s1, true));
   t_see = Add(t_see, StateSentence(w1, false));
   if(held && d_risk[s1] >= 26)
      t_see = Add(t_see, "{o}Le " + CCY[s1] + " s'essouffle : le risque qu'il se retourne monte.{0}");
   if(held && d_risk[w1] >= 26)
      t_see = Add(t_see, "{o}Le " + CCY[w1] + " s'essouffle : le risque qu'il se retourne monte.{0}");
   string ldrN = "";
   int ldr = LeadersOnZone(s1, 1, ldrN);
   if(held && ldr >= InpLeaders)
      t_see = Add(t_see, "{o}Les paires du " + CCY[s1] + " arrivent sur des zones majeures{0} (" + ldrN + (ldr > 3 ? "…" : "") + ") : le mouvement va ralentir.");

   // 2. tes positions (règles 4 et 5)
   int nProt = 0, nPos = 0;
   string seen = "|";
   for(int i = PositionsTotal() - 1; i >= 0; i--)
     {
      string sym = PositionGetSymbol(i);
      if(sym == "")
         continue;
      long typ = PositionGetInteger(POSITION_TYPE);
      string key = sym + (typ == POSITION_TYPE_BUY ? "+" : "-");
      if(StringFind(seen, "|" + key + "|") >= 0)
         continue;
      seen += key + "|";
      int pp = -1;
      for(int p = 0; p < 28; p++)
         if(g_sym[p] == sym)
            pp = p;
      if(pp < 0)
         continue;
      nPos++;
      int b = CIdx(StringSubstr(PN[pp], 0, 3)), q = CIdx(StringSubstr(PN[pp], 3, 3));
      int sideP = (typ == POSITION_TYPE_BUY) ? 1 : -1;
      int st = (sideP > 0) ? b : q, wk = (sideP > 0) ? q : b;
      int rs = SvRead(st), rw = SvRead(wk);
      string lab = "{b}" + PN[pp] + " " + SideWord(sideP) + "{0}";
      string line;
      if(rs == 3 || rw == 3)
        {
         nProt++;
         int who = (rs == 3) ? st : wk;
         line = lab + " : {r}le " + CCY[who] + " se retourne{0}. Prends une partielle et garde ton stop d'origine.";
        }
      else if(d_wins[st] <= 4 || d_wins[wk] >= 3)
         line = lab + " : le duel s'est cassé, mais le " + CCY[st] + " et le " + CCY[wk] + " ne se retournent pas. Duel cassé n'est pas tendance cassée : garde l'idée, sors seulement si l'un d'eux se retourne.";
      else
         line = lab + " : {g}l'idée tient{0}, laisse travailler.";
      if(AgainstFond(st, true) || AgainstFond(wk, false))
         line += " {o}À noter{0} : le " + (AgainstFond(st, true) ? CCY[st] : CCY[wk]) + " va contre son fond du mois, reste attentif.";
      bool inGrid = ((st == s1 || st == s2) && (wk == w1 || wk == w2));
      if(!inGrid)
         line += " {o}Ce n'est pas une paire du plan du jour : vérifie que ce n'est pas du FOMO.{0}";
      t_pos = Add(t_pos, line);
     }

   if(!d_open)
     {
      t_v = T_CLOSED;
      t_word = "MARCHÉ FERMÉ";
      t_sum = "Le marché est fermé. Je relis la dernière séance.";
      t_dec = "Prépare 23 h : regarde qui est fort et qui est faible sur la semaine et le mois, c'est le fond de demain.";
      return;
     }

   // 3. le choix de la paire : 1×1, puis 2×1, puis 1×2 — la première propre qui a de la place
   TCand C[4];
   int nc = 0;
   Candidate(C[nc++], "1×1", s1, w1);
   Candidate(C[nc++], "2×1", s2, w1);
   Candidate(C[nc++], "1×2", s1, w2);
   if(InpAllow2x2)
      Candidate(C[nc++], "2×2", s2, w2);
   int ch = -1, firstOk = -1;
   string skip = "";
   for(int i = 0; i < nc; i++)
     {
      if(C[i].p < 0)
         continue;
      if(!C[i].ok)
        {
         if(held)
            skip = Add(skip, "Pas " + PN[C[i].p] + " (" + C[i].cell + ") : " + C[i].why + ".");
         continue;
        }
      PlanOf(C[i]);
      if(firstOk < 0)
         firstOk = i;
      if(ch < 0 && C[i].planOk && C[i].room)
         ch = i;
      else if(ch < 0 && C[i].planOk && !C[i].room)
         skip = Add(skip, "Pas " + PN[C[i].p] + " (" + C[i].cell + ") : " + (i == 0 ? "c'est le meilleur duel, mais " : "") + C[i].noRoom + ".");
     }

   if(nProt > 0)
     {
      t_v = T_PROT;
      t_word = "PROTÉGER";
      t_col = C_BEAR;
      t_sum = "Une de tes positions va contre une devise qui se retourne : protège-la d'abord.";
     }

   // v1.01 : la paire du graphique d'abord
   int cp = -1;
   for(int p = 0; p < 28; p++)
      if(g_sym[p] == _Symbol)
         cp = p;
   if(cp >= 0)
     {
      ChartPair(cp, C, ch, held, nPos);
      return;
     }

   // pas de duel net, ou aucune case propre : la piste du fond (règle 9)
   if(!held || ch < 0)
     {
      TCand FD;
      bool piste = FondPiste(FD);
      if(t_v != T_PROT)
        {
         if(nPos > 0)
           {
            t_v = T_HOLD;
            t_word = "TENIR";
            t_col = C_WARN;
            t_sum = "Rien de neuf à prendre : suis ta position.";
           }
         else if(piste && (FD.on >= 0 || (FD.ent >= 0 && MathAbs(FD.px - FD.zPx) / FD.a <= InpReachAtr)))
           {
            t_v = T_PISTE;
            t_word = "PISTE DU FOND";
            t_col = C_BLUE;
            t_pairTag = PN[FD.p] + " " + SideWord(FD.side);
            t_sum = "Le duel du jour ne désigne rien de propre, mais le fond, lui, est clair.";
           }
         else if(!held)
           {
            t_v = T_NONE;
            t_word = "PAS D'OPPORTUNITÉ";
            t_col = C_T2;
            t_sum = "Il faut un vrai duel : une devise qui bat presque toutes les autres contre une qui perd presque tout.";
           }
         else
           {
            t_v = T_WAIT;
            t_word = "ATTENDRE";
            t_col = C_WARN;
            t_sum = (firstOk >= 0) ? "Le duel tient, mais les bonnes paires n'ont plus de place." : "Le duel tient, mais aucune paire de la grille n'est propre en ce moment.";
           }
        }
      t_why = skip;
      if(piste)
        {
         string pn = PN[FD.p];
         t_why = Add(t_why, "Le fond dit {g}" + CCY[FD.s] + " fort{0} et {r}" + CCY[FD.w] + " faible{0}, et aujourd'hui ils vont déjà dans ce sens : {b}" + pn + " " + SideWord(FD.side)
                     + "{0} est la paire du fond, même si le duel ne l'a pas encore confirmée.");
         string where = (FD.on >= 0) ? "Le prix est sur sa zone " + FD.zN + " (" + Px(FD.p, FD.zPx) + ")" : "Sa zone est " + FD.zN + " (" + Px(FD.p, FD.zPx) + ")";
         t_dec = where + ". " + SideVerb(FD.side) + " " + pn + " seulement si une bougie M5 rejette la zone et clôture au-delà. " + PlanTxt(FD)
                 + (t_v == T_PROT ? " Mais protège ta position d'abord." : "");
        }
      else if(held && firstOk >= 0 && C[firstOk].planOk)
        {
         TCand K = C[firstOk];
         t_dec = "Ne poursuis pas le prix. Attends le retour de " + PN[K.p] + " sur " + (K.ent >= 0 ? K.zN + " (" + Px(K.p, K.zPx) + ")" : "sa zone") + ", là il y aura de nouveau de la place.";
        }
      else
         t_dec = (t_v == T_PROT) ? "Protège ta position. Ensuite, attends qu'un duel se forme." : "Ne force rien. Attends qu'un duel se forme, je te le dirai.";
      return;
     }

   // 4. la paire choisie par le duel
   TCand K = C[ch];
   string fondOk = (FondDir(K.s) > 0 && FondDir(K.w) < 0) ? ", dans le sens du fond" : "";
   t_why = "{g}" + PN[K.p] + " " + SideWord(K.side) + "{0} : le " + CCY[K.s] + " est fort et le " + CCY[K.w] + (K.w == w1 ? " est le dernier" : " est faible") + fondOk
           + ". Le " + CCY[K.s] + " ne recule pas face au " + CCY[K.w] + " et le " + CCY[K.w] + " ne remonte pas face au " + CCY[K.s] + ".";
   t_why = Add(t_why, FondSentence(K.s, true, true));
   t_why = Add(t_why, FondSentence(K.w, false, true));
   t_why = Add(t_why, skip);
   DecideOn(K, ldr, nPos);
  }

// la décision sur une paire (celle du graphique, ou celle que propose le duel)
void DecideOn(TCand &K, const int ldr, const int nPos)
  {
   string pn = PN[K.p], se = SideWord(K.side);
   if(t_pairTag == "")
      t_pairTag = pn + " " + se;
   string zTxt = K.zN + " (" + Px(K.p, K.zPx) + ")";
   string gate = " Dans le Gate : tape " + Px(K.p, K.zPx) + " dans Entrée.";
   if(t_v == T_PROT)
     {
      t_dec = "Protège ta position d'abord. Ensuite seulement : " + pn + " " + se + " sur " + zTxt + ".";
      return;
     }
   if(nPos > 0)
     {
      t_v = T_HOLD;
      t_word = "TENIR";
      t_col = C_BULL;
      t_sum = "Tu as une position : suis-la. Une seule position par devise.";
      t_dec = "Garde ta position tant que sa lecture tient. Prochaine idée quand elle sera fermée : " + pn + " " + se + " sur " + zTxt + ".";
      return;
     }
   if(!K.room)
     {
      t_v = T_WAIT;
      t_word = "ATTENDRE";
      t_col = C_WARN;
      t_sum = pn + " n'a pas la place en ce moment : " + K.noRoom + ".";
      t_dec = "Ne poursuis pas le prix. Attends un retour sur " + (K.ent >= 0 ? zTxt : "une zone") + ", là il y aura de nouveau de la place.";
      return;
     }
   if(d_dqAge >= 0 && d_dqAge < 30)
     {
      t_v = T_WAIT;
      t_word = "ATTENDRE";
      t_col = C_WARN;
      t_sum = "Le duel vient de se former : laisse-le s'installer une demi-heure.";
      t_dec = "Prépare " + pn + " " + se + " sur " + zTxt + " et pose une alerte. " + PlanTxt(K);
      return;
     }
   if(ldr >= InpLeaders && K.on < 0)
     {
      t_v = T_WAIT;
      t_word = "ATTENDRE";
      t_col = C_WARN;
      t_sum = "Les leaders arrivent sur des zones majeures : laisse le mouvement ralentir.";
      t_dec = "Attends " + pn + " sur " + zTxt + ", puis entre sur le rejet. " + PlanTxt(K);
      return;
     }
   if(K.on >= 0)
     {
      t_v = T_OPP;
      t_word = "OPPORTUNITÉ";
      t_col = C_BULL;
      t_sum = pn + " est sur sa zone " + K.zN + " : c'est le moment prévu.";
      t_dec = SideVerb(K.side) + " " + pn + " sur " + zTxt + " quand une bougie M5 rejette la zone et clôture au-delà. " + PlanTxt(K) + gate;
      return;
     }
   if(K.ent >= 0 && MathAbs(K.px - K.zPx) / K.a <= InpReachAtr)
     {
      t_v = T_ORDER;
      t_word = "PLACER UN ORDRE";
      t_col = C_BLUE;
      t_sum = pn + " approche de sa zone " + K.zN + " : on l'attend dessus, sans le poursuivre.";
      t_dec = "Ordre " + se + " limite sur " + zTxt + ". " + PlanTxt(K) + gate;
      return;
     }
   t_v = T_WAIT;
   t_word = "ATTENDRE";
   t_col = C_WARN;
   t_sum = pn + " va dans le bon sens, mais le prix est encore loin de sa zone.";
   t_dec = "Ne poursuis pas. Pose une alerte sur " + zTxt + " et attends qu'il y revienne.";
  }

// v1.01 · case du duel d'une paire (« 1×1 », « 2×1 »…) ou "" si elle est hors grille
string CellOf(const int st, const int wk)
  {
   int ps = -1, pw = -1;
   for(int k = 0; k < 8; k++)
     {
      if(d_rank[k] == st)
         ps = k;
      if(d_rank[k] == wk)
         pw = k;
     }
   if(ps < 0 || pw < 0 || ps > 1 || pw < 6)
      return "";
   return IntegerToString(ps + 1) + "×" + IntegerToString(8 - pw);
  }

// v1.01 · la paire du graphique : c'est elle que Bil regarde, le coach la lit d'abord
void ChartPair(const int cp, TCand &Cg[], const int ch, const bool held, const int nPos)
  {
   int b = CIdx(StringSubstr(PN[cp], 0, 3)), q = CIdx(StringSubstr(PN[cp], 3, 3));
   int st = (d_avg[b] >= d_avg[q]) ? b : q, wk = (st == b) ? q : b;
   TCand Y;
   Y.s = st;
   Y.w = wk;
   Y.p = PIdx(st, wk, Y.side);
   Y.cell = CellOf(st, wk);
   Y.ok = true;
   Y.why = "";
   Y.room = false;
   Y.noRoom = "";
   if(!(d_avg[st] > 0 && d_avg[wk] < 0))
     {
      Y.ok = false;
      Y.why = "le " + CCY[b] + " et le " + CCY[q] + " vont dans le même sens aujourd'hui, la paire n'a pas de direction claire";
     }
   else if(SvOk())
     {
      int rs = (int)SvGet(st, "read"), rw = (int)SvGet(wk, "read");
      if(((int)SvGet(st, "re") & SvBit(wk)) != 0)
        {
         Y.ok = false;
         Y.why = "le " + CCY[st] + " recule justement face au " + CCY[wk];
        }
      else if(((int)SvGet(wk, "re") & SvBit(st)) != 0)
        {
         Y.ok = false;
         Y.why = "le " + CCY[wk] + " remonte justement face au " + CCY[st];
        }
      else if(rs == 3 || rw == 3)
        {
         Y.ok = false;
         Y.why = "le " + (rs == 3 ? CCY[st] : CCY[wk]) + " se retourne";
        }
      else if(rs == 2 || rw == 2)
        {
         Y.ok = false;
         Y.why = "le " + (rs == 2 ? CCY[st] : CCY[wk]) + " corrige trop fort";
        }
     }
   PlanOf(Y);
   string pn = PN[cp], se = SideWord(Y.side);
   t_pairTag = pn + " " + se + " · " + (Y.cell != "" ? Y.cell : "hors grille");
   string why = "{b}Ta paire : " + pn + "{0}. Depuis l'ouverture, le " + CCY[st] + " est plus fort que le " + CCY[wk] + " : le sens est " + (Y.side > 0 ? "à l'achat" : "à la vente") + ".";
   if(Y.cell != "")
      why += " C'est le " + Y.cell + " du duel.";
   else
      why += " Elle est hors de la grille du duel : c'est ta lecture, le duel regarde d'autres devises.";
   t_why = why;
   t_why = Add(t_why, FondSentence(st, true, true));
   t_why = Add(t_why, FondSentence(wk, false, true));
   if(st != d_rank[0])
      t_why = Add(t_why, StateSentence(st, true));
   if(wk != d_rank[7])
      t_why = Add(t_why, StateSentence(wk, false));
   if(!held)
      t_why = Add(t_why, "Le duel du jour n'est pas net : sois plus exigeant sur la zone et le rejet.");
   if(ch >= 0 && Cg[ch].p != cp)
      t_why = Add(t_why, "Le duel, lui, propose {g}" + PN[Cg[ch].p] + " " + SideWord(Cg[ch].side) + "{0} (" + Cg[ch].cell + ").");
   if(!Y.ok || !Y.planOk)
     {
      if(t_v != T_PROT)
        {
         t_v = (nPos > 0) ? T_HOLD : T_WAIT;
         t_word = (nPos > 0) ? "TENIR" : "ATTENDRE";
         t_col = C_WARN;
         t_sum = !Y.ok ? "Pas maintenant sur " + pn + " : " + Y.why + "." : "Je n'ai pas de zone ou de prix sur " + pn + " pour l'instant.";
        }
      t_dec = !Y.ok ? "Attends que " + pn + " retrouve une direction propre, ou regarde la paire que propose le duel." : "Attends les données de " + pn + ".";
      return;
     }
   string ldrN = "";
   int ldr = LeadersOnZone(st, 1, ldrN);
   DecideOn(Y, ldr, nPos);
  }

//==================================================================
//  PANNEAU
//==================================================================
string Plain(const string rich)
  {
   string o = "";
   int L = StringLen(rich);
   for(int i = 0; i < L; i++)
     {
      ushort ch = StringGetCharacter(rich, i);
      if(ch == '{' && i + 2 < L && StringGetCharacter(rich, i + 2) == '}')
        {
         if(StringGetCharacter(rich, i + 1) == 'n')
            o += " ";
         i += 2;
         continue;
        }
      o += ShortToString(ch);
     }
   return o;
  }

void Notify(const string msg)
  {
   if(InpPush)
      SendNotification(StringSubstr("Trader Learning : " + msg, 0, 250));
   if(InpSound)
      PlaySound("alert.wav");
   if(InpAlertBox)
      Alert("Trader Learning : ", msg);
  }

void CheckAlerts()
  {
   string k = t_word + "|" + t_pairTag;
   if(g_lastWord != "" && k != g_lastWord && (t_v == T_OPP || t_v == T_ORDER || t_v == T_PROT || t_v == T_PISTE))
      Notify(t_word + " · " + StringSubstr(Plain(t_dec), 0, 200));
   g_lastWord = k;
  }

void Header(const int W)
  {
   datetime bn;
   string ses = Session(bn);
   Bx("hd", 0, 0, W, 26, C_HEAD, C_LINE);
   Lb("t1", 10, 6, "TRADER LEARNING", C_GOLD, FONTB, 9);
   string sub = TimeToString(bn, TIME_MINUTES) + " Bénin · " + ses;
   if(g_collapsed)
      sub += " · " + t_word;
   Lb("t2", 10 + TW("TRADER LEARNING", FONTB, 9) + 12, 7, sub, g_collapsed ? t_col : C_T3, FONT, 8);
   Bt("am", W - 90, 4, 26, 18, "A-");
   Bt("ap", W - 60, 4, 26, 18, "A+");
   Bt("col", W - 30, 4, 22, 18, g_collapsed ? "+" : "-");
  }

int Row(const string id, const int y, const string label, const color lc, const string rich, const int W)
  {
   Lb(id + "L", 12, y + 1, label, lc, FONTB, 7);
   return Rich(id, 96, y, W - 96 - 12, rich, C_T1, FONT, 9, 17) + 8;
  }

void Draw()
  {
   int W = 580;
   g_W = W;
   Bx("bg", 0, 0, W, g_H, C_BG, C_LINE);
   Header(W);
   if(g_collapsed)
     {
      g_H = 26;
      Bx("bg", 0, 0, W, g_H, C_BG, C_LINE);
      return;
     }
   int y = 34;
   int vy = y;
   Bx("vb", 0, vy, W, 10, C_VBG, C_LINE);
   y += 8;
   Lb("vw", 12, y, t_word, t_col, FONTB, 16);
   if(t_pairTag != "")
      Lb("vg", 12 + TW(t_word, FONTB, 16) + 12, y + 9, t_pairTag, C_T1, FONTB, 9);
   y += 30;
   y += Rich("vs", 12, y, W - 24, t_sum, C_T2, FONT, 9, 16) + 6;
   Bx("vb", 0, vy, W, y - vy, C_VBG, C_LINE);
   y += 10;
   if(t_see != "")
      y += Row("r1", y, "JE VOIS", C_T3, t_see, W);
   if(t_why != "")
      y += Row("r2", y, "LA PAIRE", C_T3, t_why, W);
   if(t_pos != "")
      y += Row("r3", y, "TES POSITIONS", C_GOLD, t_pos, W);
   y += 2;
   int ty = y;
   Bx("tb", 10, ty, W - 20, 10, C_TODO, C_TODOB);
   Lb("tL", 20, ty + 8, "À FAIRE", C_BLUE, FONTB, 7);
   int th = Rich("tt", 90, ty + 6, W - 110, t_dec, C_T1, FONT, 9, 17);
   Bx("tb", 10, ty, W - 20, th + 12, C_TODO, C_TODOB);
   y = ty + th + 20;
   string src = (d_ok ? "{g}●{0} Devises" : "{r}●{0} Devises absent") + "  " + (SvOk() ? "{g}●{0} Analyste" : "{r}●{0} Analyste absent")
                + "  ·  lecture selon la méthode de Bil, pas un conseil financier · le Gate exécute";
   y += Rich("ft", 12, y, W - 24, src, C_T4, FONT, 7, 14) + 6;
   g_H = y;
   Bx("bg", 0, 0, W, g_H, C_BG, C_LINE);
  }

void Redraw()
  {
   g_used = "|";
   g_spW = MathMax(1, TW("x x", FONT, 8) - TW("xx", FONT, 8));
   Think();
   CheckAlerts();
   Draw();
   Sweep();
   if(g_changed)
      ChartRedraw(0);
   g_changed = false;
  }

void SetScale()
  {
   g_k = MathMax(0.5, MathMin(2.0, (InpScale + g_scaleAdj) / 100.0));
   long dpi = TerminalInfoInteger(TERMINAL_SCREEN_DPI);
   g_dpiK = (InpTextFix > 0) ? InpTextFix / 100.0 : ((dpi > 96) ? dpi / 96.0 : 1.0);
  }

//==================================================================
//  CYCLE
//==================================================================
int OnInit()
  {
   ForgetAll();
   g_px = InpX;
   g_py = InpY;
   if(GlobalVariableCheck(CK("x")))
     {
      g_px = (int)GlobalVariableGet(CK("x"));
      g_py = (int)GlobalVariableGet(CK("y"));
     }
   if(GlobalVariableCheck(CK("sca")))
      g_scaleAdj = (int)GlobalVariableGet(CK("sca"));
   g_collapsed = GlobalVariableCheck(CK("col")) && (GlobalVariableGet(CK("col")) > 0.5);
   for(int p = 0; p < 28; p++)
     {
      g_sym[p] = Resolve(PN[p]);
      g_atr[p] = 0;
      g_atrT[p] = 0;
      g_adr[p] = 0;
      g_adrT[p] = 0;
     }
   for(int k = 0; k < 4; k++)
     {
      d_eP[k] = -1;
      d_eSt[k] = 0;
      d_eLvl[k] = -1;
     }
   for(int c = 0; c < 8; c++)
     {
      d_wins[c] = -1;
      d_wk[c] = -1;
      d_mn[c] = -1;
      d_risk[c] = -1;
      d_rank[c] = c;
     }
   SetScale();
   ChartSetInteger(0, CHART_EVENT_MOUSE_MOVE, true);
   EventSetTimer(3);
   Redraw();
   return INIT_SUCCEEDED;
  }

void OnDeinit(const int reason)
  {
   EventKillTimer();
   ObjectsDeleteAll(0, PFX);
   ChartRedraw(0);
  }

void OnTimer()
  {
   if(!g_drag)
      Redraw();
  }

int OnCalculate(const int rates_total, const int prev_calculated, const datetime &time[], const double &open[],
                const double &high[], const double &low[], const double &close[], const long &tick_volume[],
                const long &volume[], const int &spread[])
  {
   return rates_total;
  }

void OnChartEvent(const int id, const long &lparam, const double &dparam, const string &sparam)
  {
   if(id == CHARTEVENT_MOUSE_MOVE)
     {
      int mx = (int)lparam, my = (int)dparam;
      bool down = (((uint)StringToInteger(sparam)) & 1) == 1;
      if(down && !g_drag)
        {
         if(mx >= g_px && mx <= g_px + S(g_W - 100) && my >= g_py && my <= g_py + S(26))
           {
            g_drag = true;
            g_dx = mx - g_px;
            g_dy = my - g_py;
            ChartSetInteger(0, CHART_MOUSE_SCROLL, false);
           }
        }
      else if(down && g_drag)
        {
         g_px = MathMax(0, mx - g_dx);
         g_py = MathMax(0, my - g_dy);
         g_used = "|";
         Draw();
         Sweep();
         if(g_changed)
            ChartRedraw(0);
         g_changed = false;
        }
      else if(!down && g_drag)
        {
         g_drag = false;
         ChartSetInteger(0, CHART_MOUSE_SCROLL, true);
         GlobalVariableSet(CK("x"), g_px);
         GlobalVariableSet(CK("y"), g_py);
        }
      return;
     }
   if(id != CHARTEVENT_OBJECT_CLICK || StringFind(sparam, PFX) != 0)
      return;
   string o = StringSubstr(sparam, StringLen(PFX));
   ObjectSetInteger(0, sparam, OBJPROP_STATE, false);
   if(o == "col")
     {
      g_collapsed = !g_collapsed;
      GlobalVariableSet(CK("col"), g_collapsed ? 1 : 0);
     }

   else if(o == "am" || o == "ap")
     {
      g_scaleAdj = (int)MathMax(-50, MathMin(100, g_scaleAdj + (o == "ap" ? 10 : -10)));
      GlobalVariableSet(CK("sca"), g_scaleAdj);
      SetScale();
      ForgetAll();
     }
   else
      return;
   Redraw();
  }
//+------------------------------------------------------------------+
