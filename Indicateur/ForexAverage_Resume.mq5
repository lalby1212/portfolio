//+------------------------------------------------------------------+
//| ForexAverage_Resume.mq5                                   v1.04   |
//| Forex Average LLC                                                 |
//|                                                                   |
//| RÉSUMÉ : le seul panneau à lire en premier.                       |
//| Il ne calcule rien : il LIT ce que les autres outils publient     |
//| (v1 : Devises v1.04) et le dit en phrases simples.                |
//|  - un outil arrêté ou des données de plus de 30 s → « — »         |
//|  - marché fermé → « MARCHÉ FERMÉ », jamais un faux duel           |
//| Observation seulement : aucun ordre.                              |
//+------------------------------------------------------------------+
#property copyright   "Forex Average LLC"
#property version     "1.08"
#property description "Résumé : lit Devises (puis Pivots, Analyste, Gate) et dit ce qui se passe. Observation seulement."
#property indicator_chart_window
#property indicator_buffers 0
#property indicator_plots   0

#include <Generic\HashMap.mqh>

input group "=== Panneau ==="
input int  InpX        = 20;     // Position X de départ (ensuite : glisser l'en-tête)
input int  InpY        = 420;    // Position Y de départ
input int  InpScale    = 100;    // Taille en % (50 à 200)
input bool InpHoriz    = false;  // Démarrer en bande horizontale (bouton H ensuite)
input int  InpTextFix  = 0;      // Correction de mesure du texte en % (0 = auto)
input bool InpDockTrader = true; // v1.08 : s'afficher dans l'onglet RÉSUMÉ du Trader (même graphique)

input group "=== Alertes (v1.03) ==="
input bool InpPush     = true;   // Notification sur le téléphone (MT5 : Outils > Options > Notifications)
input bool InpSound    = true;   // Son dans MT5
input bool InpAlertBox = false;  // Fenêtre d'alerte MT5

//==================================================================
//  APPARENCE
//==================================================================
#define PFX     "FAR_"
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

// v1.02 · qualité du duel /5 et régime : chiffres du test 12 mois, rien de recalculé ici
void QualityTxt(const bool held)
  {
   if(!held || d_dqScore < 0 || d_dqScore > 5)
      r_dq = "{4}pas de duel tenu{0}";
   else
     {
      int q = d_dqScore;
      string c = (q >= 4) ? "{g}" : (q >= 2 ? "{o}" : "{r}");
      r_dq = c + IntegerToString(q) + "/5{0} → le duel tient 2 h dans " + c + IntegerToString(DQ_HOLD[q]) + " %{0} des cas";
      string miss = "";
      string nm[5] = {"duel plein", "âge > 30 min", "0 rotation", "gros écart", "nette avance sur les n°2"};
      for(int b = 0; b < 5; b++)
         if((d_dqBits & (1 << b)) == 0)
            miss += (miss != "" ? ", " : "") + nm[b];
      if(miss != "")
         r_dq += "{n}{3}manque :{0} " + miss;
     }
   r_dq += "{n}{3}en place depuis{0} " + AgeTxt(d_dqAge) + " · " + (d_dqRot < 0 ? "rotations —" : IntegerToString(d_dqRot) + " rotation" + (d_dqRot > 1 ? "s" : "") + " sur 1 h");
   if(d_dispRel < 0)
      r_rg = "{4}—{0}";
   else
     {
      int pct = (d_dispRel < 0.7) ? 62 : (d_dispRel < 1.0 ? 77 : (d_dispRel < 1.4 ? 84 : 92));
      string c = (pct >= 84) ? "{g}" : (pct >= 77 ? "{o}" : "{r}");
      string tr = (d_dispTrend > 0) ? "en hausse" : (d_dispTrend < 0 ? "en baisse" : "stable");
      r_rg = "dispersion " + c + DoubleToString(d_dispRel, 1) + "× la normale{0} → les duels tiennent 2 h dans " + c + IntegerToString(pct) + " %{0} · " + tr;
     }
  }

// v1.03 · entrée au plus proche : repli sur le niveau le plus proche avec duel tenu (testé sur les données FTMO)
void EntryTxt()
  {
   string nm[4] = {"1×1", "1×2", "2×1", "2×2"};
   string on = "", near = "";
   for(int k = 0; k < 4; k++)
     {
      if(d_eP[k] < 0 || d_eLvl[k] < 0)
         continue;
      string pn = PN[d_eP[k]], se = (d_eSide[k] > 0) ? "achat" : "vente";
      string lv = ELV[d_eLvl[k]] + " " + DoubleToString(d_ePx[k], d_eDg[k]);
      if(d_eSt[k] == 2)
        {
         if(r_enK < 0)
            r_enK = k;
         on += (on != "" ? "{n}" : "") + "{g}" + nm[k] + " " + pn + " " + se + " · SUR " + lv + "{0} · stop 1 ATR " + DoubleToString(d_eS1[k], d_eDg[k])
               + " {4}(1,5 ATR " + DoubleToString(d_eS15[k], d_eDg[k]) + "){0} · sortie : duel cassé";
        }
      else if(d_eSt[k] == 1)
         near += (near != "" ? "{n}" : "") + "{o}" + nm[k] + " " + pn + " approche " + lv + "{0} (" + DoubleToString(d_eDist[k], 1) + " ATR)";
      else if(d_eSt[k] == 3)
         near += (near != "" ? "{n}" : "") + "{r}" + nm[k] + " " + pn + " a cassé " + lv + "{0} : pas d'entrée sur ce niveau";
     }
   r_en = on;
   if(near != "")
      r_en += (r_en != "" ? "{n}" : "") + near;
   if(r_en == "")
      r_en = "{4}aucune paire de la grille sur son niveau le plus proche{0}";
  }

void Notify(const string msg)
  {
   if(InpPush)
      SendNotification(StringSubstr("Résumé : " + msg, 0, 250));
   if(InpSound)
      PlaySound("alert.wav");
   if(InpAlertBox)
      Alert("Résumé : ", msg);
  }

// alertes : une seule fois par niveau et par jour, et à chaque changement de verdict important
void CheckAlerts()
  {
   if(r_v == V_NODATA || r_v == V_CLOSED)
      return;
   datetime bn;
   Session(bn);
   string dkey = IntegerToString((long)((bn - 23 * 3600) / 86400));
   for(int k = 0; k < 4; k++)
     {
      if(d_eSt[k] != 2 || d_eP[k] < 0 || d_eLvl[k] < 0)
         continue;
      string key = PFX + "al_" + dkey + "_" + IntegerToString(d_eP[k]) + "_" + IntegerToString(d_eLvl[k]);
      if(GlobalVariableCheck(key))
         continue;
      GlobalVariableSet(key, 1);
      GlobalVariableSetOnCondition(key, 1, 1);
      Notify(PN[d_eP[k]] + ((d_eSide[k] > 0) ? " achat" : " vente") + " sur " + ELV[d_eLvl[k]] + " " + DoubleToString(d_ePx[k], d_eDg[k])
             + " · stop 1 ATR " + DoubleToString(d_eS1[k], d_eDg[k]) + " · sortie : duel cassé");
     }
   string vk = r_word;
   if(vk != g_lastVerdict && (r_v == V_HELD || r_v == V_BREAK || r_v == V_PRUD) && g_lastVerdict != "")
      Notify(r_word + " · " + StringSubstr(r_sent, 0, 150));
   g_lastVerdict = vk;
  }

void Build()
  {
   r_nAlert = 0;
   r_note = "";
   r_duel = "";
   r_sv = "";
   r_grid = "";
   r_wk = "";
   r_mn = "";
   r_todo = "";
   r_grid1 = "";
   r_lv = "";
   r_dq = "";
   r_rg = "";
   r_en = "";
   r_enK = -1;
   ReadDevises();
   if(!d_ok)
     {
      r_v = V_NODATA;
      r_word = "PAS DE DONNÉES";
      r_col = C_T3;
      r_sent = (d_age > 60) ? "Devises ne répond plus depuis " + IntegerToString((int)d_age) + " s." : "Devises v1.07 n'est pas lancé, ou ses données sont incomplètes.";
      r_todo = "Lancer ou relancer Devises (v1.07) sur un graphique.";
      return;
     }
   int s1 = d_rank[0], s2 = d_rank[1], w1 = d_rank[7], w2 = d_rank[6];
   bool held = (d_wins[s1] >= 6 && d_wins[w1] <= 1);

   // --- duel cassé ? (règle 6 : la forte tombe à 4/7 ou moins, ou la faible remonte à 3/7 ou plus)
   datetime bn;
   Session(bn);
   long key = (long)((bn - 23 * 3600) / 86400);       // une « journée » commence à 23h (Bénin)
   if(key != g_hKey)
     {
      g_hS = -1;
      g_hW = -1;
      g_hKey = key;
     }
   bool brk = false;
   string brkTxt = "";
   if(d_open && g_hS >= 0 && g_hW >= 0 && !(held && s1 == g_hS && w1 == g_hW))
     {
      if(d_wins[g_hS] <= 4 || d_wins[g_hW] >= 3)
        {
         brk = true;
         brkTxt = "Le duel " + CCY[g_hS] + " / " + CCY[g_hW] + " a cassé : " + CCY[g_hS] + " " + Wn(d_wins[g_hS]) + ", " + CCY[g_hW] + " " + Wn(d_wins[g_hW]) + ".";
        }
     }
   if(d_open && held)
     {
      g_hS = s1;
      g_hW = w1;
     }
   GlobalVariableSet(CK("hS"), g_hS);
   GlobalVariableSet(CK("hW"), g_hW);
   GlobalVariableSet(CK("hKey"), (double)g_hKey);

   // --- lignes (lues telles quelles)
   r_duel = WCode(d_wins[s1]) + CCY[s1] + " " + Wn(d_wins[s1]) + "{0} · " + WCode(d_wins[w1]) + CCY[w1] + " " + Wn(d_wins[w1]) + "{0} · "
            + (held ? "{g}tenu{0}" : "{o}pas tenu{0}") + " · risque " + RiskTxt(d_risk[s1]) + " / " + RiskTxt(d_risk[w1]);
   string se;
   string p11 = PairOf(s1, w1, se);
   r_grid1 = p11 + " " + se + " · 1×1";
   string g = "";
   int ss[4], ww[4];
   string nm[4] = {"1×1", "1×2", "2×1", "2×2"};
   ss[0] = s1; ww[0] = w1;
   ss[1] = s1; ww[1] = w2;
   ss[2] = s2; ww[2] = w1;
   ss[3] = s2; ww[3] = w2;
   for(int i = 0; i < 4; i++)
     {
      string sn;
      string pp = PairOf(ss[i], ww[i], sn);
      g += (i > 0 ? " · " : "") + nm[i] + " " + pp + " " + sn;
     }
   r_grid = g + " {4}(le Gate décide){0}";
   int aw = Agree(d_wk[s1], d_wk[w1]), am = Agree(d_mn[s1], d_mn[w1]);
   r_wk = WCode(d_wk[s1]) + CCY[s1] + " " + Wn(d_wk[s1]) + "{0} · " + WCode(d_wk[w1]) + CCY[w1] + " " + Wn(d_wk[w1]) + "{0} → "
          + (d_wkY ? "{o}encore molle : le mois compte plus{0}" : AgreeTxt(aw));
   r_mn = WCode(d_mn[s1]) + CCY[s1] + " " + Wn(d_mn[s1]) + "{0} · " + WCode(d_mn[w1]) + CCY[w1] + " " + Wn(d_mn[w1]) + "{0} → "
          + (d_mnY ? "{o}début de mois : peu de données{0}" : AgreeTxt(am));
   r_wk += RankTxt("sem.", d_wk, d_wkA);                 // v1.01 : premier et dernier, pour comparer d'un coup d'œil
   r_mn += RankTxt("du mois", d_mn, d_mnA);
   r_lv = LevelsTxt(s1, w1);
   r_sv = SvOk() ? SvLine(s1) + "{n}" + SvLine(w1) : "{4}lancer l'Analyste 2.14 pour la lecture des devises{0}";
   QualityTxt(held);
   EntryTxt();

   // --- verdict
   if(!d_open)
     {
      r_v = V_CLOSED;
      r_word = "MARCHÉ FERMÉ";
      r_col = C_T3;
      r_sent = "Dernière séance (" + TimeToString(d_lastq, TIME_DATE | TIME_MINUTES) + " serveur) ci-dessous. Réouverture dimanche 23h (Bénin).";
      r_todo = "Préparer 23h : relire le duel de la semaine et du mois.";
     }
   else if(brk && !held)
     {
      r_v = V_BREAK;
      r_word = "PROTÉGER";
      r_col = C_BEAR;
      r_sent = brkTxt;
      r_todo = "Duel cassé : sortir de l'idée ou réduire, selon ta règle.";
      int hr = SvRead(g_hS), wr = SvRead(g_hW);           // v1.06 : duel cassé ne veut pas dire tendance cassée
      if((hr == 0 || hr == 1) && wr != 3)
         r_todo = "Duel cassé, mais " + CCY[g_hS] + " en " + (hr == 0 ? "tendance" : "correction") + " (ses familles tiennent) : l'idée tient, attendre la zone. Sortir si la lecture passe en RETOURNEMENT.";
      else if(hr == 3 || wr == 3)
         r_todo = "Duel cassé et " + (hr == 3 ? CCY[g_hS] : CCY[g_hW]) + " en RETOURNEMENT : sortir de l'idée ou réduire.";
     }
   else if(held && (d_risk[s1] >= 26 || d_risk[w1] >= 26))
     {
      r_v = V_PRUD;
      r_word = "PRUDENCE";
      r_col = C_WARN;
      r_sent = "Duel tenu, mais risque de retournement élevé (test 12 mois).";
      r_todo = "Position ouverte : partielle, stop d'origine gardé. Pas de nouvelle entrée tardive.";
     }
   else if(held)
     {
      r_v = V_HELD;
      r_word = "DUEL TENU";
      r_col = C_BULL;
      r_sent = CCY[s1] + " contre " + CCY[w1] + " : chercher l'entrée sur la zone. Le Gate décide.";
      if(r_enK >= 0)
         r_todo = PN[d_eP[r_enK]] + " est sur " + ELV[d_eLvl[r_enK]] + " : entrée au plus proche possible. Stop derrière le niveau, sortie quand le duel casse.";
      else if(d_dqAge >= 0 && d_dqAge <= 30)
         r_todo = "Nouveau duel (" + AgeTxt(d_dqAge) + ") : attendre qu'il ait 30 min avant d'entrer. Préparer " + p11 + " " + se + ".";
      else
         r_todo = "Préparer " + p11 + " " + se + " : poser l'alerte sur sa zone (Pivots).";
     }
   else
     {
      r_v = V_WAIT;
      r_word = "ATTENDRE";
      r_col = C_WARN;
      r_sent = "Pas de duel tenu : il faut une forte à 6/7 ou plus contre une faible à 1/7 ou moins.";
      r_todo = "Ne rien forcer : attendre qu'un duel se forme.";
     }

   // --- alertes (les plus graves d'abord)
   if(brk && held)
      AddAlert("{r}" + brkTxt + "{0} Protéger les positions de l'ancien duel.");
   if(d_open)
     {
      if(d_risk[s1] >= 26)
         AddAlert("{r}Risque " + IntegerToString(d_risk[s1]) + " %{0} sur " + CCY[s1] + " : protéger par une partielle.");
      if(d_risk[w1] >= 26)
         AddAlert("{r}Risque " + IntegerToString(d_risk[w1]) + " %{0} sur " + CCY[w1] + " : protéger par une partielle.");
     }
   if(!d_mnY && d_mn[s1] >= 0 && d_mn[s1] <= 1)
      AddAlert(CCY[s1] + " forte aujourd'hui mais {r}" + Wn(d_mn[s1]) + " sur le mois{0} : contre la tendance du mois.");
   if(!d_mnY && d_mn[w1] >= 6)
      AddAlert(CCY[w1] + " faible aujourd'hui mais {g}" + Wn(d_mn[w1]) + " sur le mois{0} : contre la tendance du mois.");
   if(held && SvRead(s1) == 3)
      AddAlert("{r}" + CCY[s1] + " en RETOURNEMENT{0} (sens, niveaux, familles) malgré le duel : protéger.");
   if(held && SvRead(w1) == 3 && r_nAlert < 3)
      AddAlert("{r}" + CCY[w1] + " en RETOURNEMENT{0} (sens, niveaux, familles) malgré le duel : protéger.");
   if(!d_wkY && aw < 0 && r_nAlert < 3)
      AddAlert("La semaine va {r}contre{0} le duel du jour : mouvement plus fragile.");

   // --- à noter (information, pas un signal)
   if(d_open && d_fin[s1])
      r_note = "{g}" + CCY[s1] + " : fin de correction H1{0} → 60 % de continuation.";
   else if(d_open && d_fin[w1])
      r_note = "{g}" + CCY[w1] + " : fin de correction H1{0} → 60 % de continuation.";
   else if(d_wins[s1] == d_wins[s2] && d_er1[s1] >= 0 && d_er1[s2] >= 0)
     {
      int best = (d_er1[s1] >= d_er1[s2]) ? s1 : s2, oth = (best == s1) ? s2 : s1;
      r_note = "Égalité " + CCY[s1] + " / " + CCY[s2] + " à " + Wn(d_wins[s1]) + " : la plus nette est {y}" + CCY[best] + "{0} (ER 1 h " + DoubleToString(d_er1[best], 2) + " contre " + DoubleToString(d_er1[oth], 2) + ").";
     }
   else if(d_wins[w1] == d_wins[w2] && d_er1[w1] >= 0 && d_er1[w2] >= 0)
     {
      int best = (d_er1[w1] >= d_er1[w2]) ? w1 : w2, oth = (best == w1) ? w2 : w1;
      r_note = "Égalité " + CCY[w1] + " / " + CCY[w2] + " à " + Wn(d_wins[w1]) + " : la plus nette est {y}" + CCY[best] + "{0} (ER 1 h " + DoubleToString(d_er1[best], 2) + " contre " + DoubleToString(d_er1[oth], 2) + ").";
     }
  }

//==================================================================
//  DESSIN
//==================================================================
void Header(const int W)
  {
   datetime bn;
   string ses = Session(bn);
   Bx("hd", 0, 0, W, 26, C_HEAD, C_LINE);
   Lb("t1", 10, 6, "RÉSUMÉ", C_GOLD, FONTB, 9);
   string sub = TimeToString(bn, TIME_MINUTES) + " Bénin · " + ses;
   if(g_collapsed)
      sub += " · " + r_word;
   Lb("t2", 72, 7, sub, g_collapsed ? r_col : C_T3, FONT, 8);
   Bt("bh", W - 118, 4, 24, 18, g_horiz ? "V" : "H");
   Bt("am", W - 90, 4, 26, 18, "A-");
   Bt("ap", W - 60, 4, 26, 18, "A+");
   Bt("col", W - 30, 4, 22, 18, g_collapsed ? "+" : "-");
  }

int Sources(const int x, const int y, const int maxW)
  {
   string s;
   if(d_ok)
      s = "{g}● Devises " + IntegerToString((int)d_age) + " s{0}";
   else if(d_age > 60)
      s = "{r}● Devises " + IntegerToString((int)d_age) + " s{0}";
   else
      s = "{r}● Devises absent{0}";
   s += " · {4}Pivots, Analyste, Gate : à venir{0}";
   return Rich("src", x, y, maxW, "{3}sources :{0} " + s, C_T3, FONT, 7, 14);
  }

int Row(const string id, const int y, const string label, const color lc, const string rich, const int W)
  {
   Lb(id + "L", 12, y + 1, label, lc, FONTB, 7);
   return Rich(id, 96, y, W - 96 - 12, rich, C_T1, FONT, 8, 16) + 5;
  }

void DrawVertical()
  {
   int W = 520;
   g_W = W;
   Bx("bg", 0, 0, W, g_H, C_BG, C_LINE);
   Header(W);
   if(g_collapsed)
     {
      g_H = 26;
      Bx("bg", 0, 0, W, g_H, C_BG, C_LINE);
      return;
     }
   int y = 32;
   y += Sources(12, y, W - 24) + 4;
   // verdict
   int vy = y;
   Bx("vb", 0, vy, W, 10, C_VBG, C_LINE);     // hauteur réglée plus bas
   y += 8;
   Lb("vw", 12, y, r_word, r_col, FONTB, 16);
   if(r_grid1 != "" && r_v != V_NODATA)
      Lb("vg", 12 + TW(r_word, FONTB, 16) + 12, y + 9, r_grid1, C_T1, FONTB, 9);
   y += 30;
   y += Rich("vs", 12, y, W - 24, r_sent, C_T2, FONT, 8, 15) + 6;
   Bx("vb", 0, vy, W, y - vy, C_VBG, C_LINE);
   y += 8;
   if(r_v != V_NODATA)
     {
      y += Row("rd", y, "DUEL", C_T3, r_duel, W);
      y += Row("rv", y, "LECTURE", C_T3, r_sv, W);         // v1.06
      y += Row("rq", y, "QUALITÉ", C_T3, r_dq, W);
      y += Row("rr", y, "RÉGIME", C_T3, r_rg, W);
      y += Row("rs", y, "SEMAINE", C_T3, r_wk, W);
      y += Row("rm", y, "MOIS", C_T3, r_mn, W);
      y += Row("re", y, "ENTRÉE", r_enK >= 0 ? C_BULL : C_T3, r_en, W);
      y += Row("rg", y, "GRILLE", C_T3, r_grid, W);
      y += Row("rl", y, "NIVEAUX", C_T3, r_lv, W);
      for(int i = 0; i < r_nAlert; i++)
         y += Row("ra" + IntegerToString(i), y, i == 0 ? "ALERTE" : "", C_BEAR, r_alert[i], W);
      if(r_note != "")
         y += Row("rn", y, "À NOTER", C_GOLD, r_note, W);
     }
   // à faire
   y += 2;
   int ty = y;
   Bx("tb", 10, ty, W - 20, 10, C_TODO, C_TODOB);
   Lb("tL", 20, ty + 8, "À FAIRE", C_BLUE, FONTB, 7);
   int th = Rich("tt", 90, ty + 6, W - 120, r_todo, C_T1, FONT, 8, 15);
   Bx("tb", 10, ty, W - 20, th + 12, C_TODO, C_TODOB);
   y = ty + th + 20;
   Lb("ft", 12, y, "Lecture des outils · pas un conseil financier", C_T4, FONT, 7);
   y += 20;
   g_H = y;
   Bx("bg", 0, 0, W, g_H, C_BG, C_LINE);
  }

void DrawHorizontal()
  {
   int cw[5] = {200, 320, 340, 340, 250};
   int W = 0;
   for(int i = 0; i < 5; i++)
      W += cw[i];
   g_W = W;
   Bx("bg", 0, 0, W, g_H, C_BG, C_LINE);
   Header(W);
   if(g_collapsed)
     {
      g_H = 26;
      Bx("bg", 0, 0, W, g_H, C_BG, C_LINE);
      return;
     }
   int y0 = 30, x = 0, hmax = 0, h;
   // 1. verdict
   Bx("c0", x, y0 - 2, cw[0], 10, C_VBG, C_LINE);
   Lb("vw", x + 10, y0 + 2, r_word, r_col, FONTB, 13);
   h = 26 + Rich("vg", x + 10, y0 + 26, cw[0] - 20, (r_v == V_NODATA) ? r_sent : r_grid1, C_T2, FONT, 8, 14);
   hmax = MathMax(hmax, h);
   x += cw[0];
   // 2. duel · semaine · mois
   Lb("h1", x + 10, y0, "DUEL · SEMAINE · MOIS", C_T3, FONTB, 7);
   h = 16;
   if(r_v != V_NODATA)
     {
      h += Rich("d1", x + 10, y0 + h, cw[1] - 20, r_duel, C_T1, FONT, 8, 14);
      h += Rich("dv", x + 10, y0 + h, cw[1] - 20, r_sv, C_T1, FONT, 8, 14);   // v1.06
      if(d_dqScore >= 0 && d_dqScore <= 5)
         h += Rich("dq", x + 10, y0 + h, cw[1] - 20, "qualité " + ((d_dqScore >= 4) ? "{g}" : (d_dqScore >= 2 ? "{o}" : "{r}")) + IntegerToString(d_dqScore) + "/5 → " + IntegerToString(DQ_HOLD[d_dqScore]) + " %{0} · depuis " + AgeTxt(d_dqAge), C_T1, FONT, 8, 14);
      h += Rich("d2", x + 10, y0 + h, cw[1] - 20, "sem. " + r_wk, C_T1, FONT, 8, 14);
      h += Rich("d3", x + 10, y0 + h, cw[1] - 20, "mois " + r_mn, C_T1, FONT, 8, 14);
     }
   hmax = MathMax(hmax, h);
   x += cw[1];
   // 3. grille
   Lb("h2", x + 10, y0, "GRILLE", C_T3, FONTB, 7);
   h = 16;
   if(r_v != V_NODATA)
     {
      h += Rich("g1", x + 10, y0 + h, cw[2] - 20, r_grid, C_T1, FONT, 8, 14);
      h += Rich("g2", x + 10, y0 + h, cw[2] - 20, r_lv, C_T1, FONT, 8, 14);
     }
   hmax = MathMax(hmax, h);
   x += cw[2];
   // 4. alerte / à noter
   Lb("h3", x + 10, y0, "ENTRÉE · " + (r_nAlert > 0 ? "ALERTE" : "À NOTER"), r_nAlert > 0 ? C_BEAR : C_GOLD, FONTB, 7);
   h = 16;
   if(r_v != V_NODATA)
      h += Rich("en", x + 10, y0 + h, cw[3] - 20, r_en, C_T1, FONT, 8, 14);
   for(int i = 0; i < r_nAlert && i < 2; i++)
      h += Rich("a" + IntegerToString(i), x + 10, y0 + h, cw[3] - 20, r_alert[i], C_T1, FONT, 8, 14);
   if(r_nAlert == 0)
      h += Rich("an", x + 10, y0 + h, cw[3] - 20, r_note != "" ? r_note : "{4}rien de particulier{0}", C_T1, FONT, 8, 14);
   hmax = MathMax(hmax, h);
   x += cw[3];
   // 5. à faire
   Bx("c4", x, y0 - 2, cw[4], 10, C_TODO, C_TODOB);
   Lb("h4", x + 10, y0, "À FAIRE", C_BLUE, FONTB, 7);
   h = 16 + Rich("t1x", x + 10, y0 + 16, cw[4] - 20, r_todo, C_T1, FONT, 8, 14);
   hmax = MathMax(hmax, h);
   g_H = y0 + hmax + 10;
   Bx("c0", 0, y0 - 2, cw[0], g_H - y0 + 2, C_VBG, C_LINE);
   Bx("c4", W - cw[4], y0 - 2, cw[4], g_H - y0 + 2, C_TODO, C_TODOB);
   Bx("bg", 0, 0, W, g_H, C_BG, C_LINE);
  }

// v1.08 · onglet RÉSUMÉ du Trader : le Trader publie l'onglet choisi et sa position
bool g_trHidden = false;
string TrGV(const string k) { return "FA_tr_" + k + "_" + IntegerToString((long)ChartID()); }
bool TrDocked()
  {
   if(!InpDockTrader || !GlobalVariableCheck(TrGV("t")))
      return false;
   return (TimeLocal() - (datetime)(long)GlobalVariableGet(TrGV("t")) <= 15);
  }
// true = rester caché (onglet TRADER choisi) ; sinon se pose sous l'en-tête du Trader
bool TrDockSync()
  {
   if(!TrDocked())
     {
      g_trHidden = false;
      return false;
     }
   if(GlobalVariableGet(TrGV("tab")) < 0.5)
     {
      if(!g_trHidden)
        {
         ForgetAll();
         ChartRedraw(0);
         g_trHidden = true;
        }
      return true;
     }
   g_trHidden = false;
   g_px = (int)GlobalVariableGet(TrGV("x"));
   g_py = (int)GlobalVariableGet(TrGV("y"));
   return false;
  }

void Redraw()
  {
   g_used = "|";
   g_spW = MathMax(1, TW("x x", FONT, 8) - TW("xx", FONT, 8));
   Build();
   CheckAlerts();                  // les alertes partent même quand l'onglet TRADER est choisi
   if(TrDockSync())
      return;
   if(g_horiz)
      DrawHorizontal();
   else
      DrawVertical();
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
   // v1.05 : efface les restes du Résumé laissés par un modèle ou un profil enregistré
   //         (ils n'étaient connus de personne, donc jamais effacés : texte figé à côté du panneau)
   ForgetAll();
   g_px = InpX;
   g_py = InpY;
   if(GlobalVariableCheck(CK("x")))
     {
      g_px = (int)GlobalVariableGet(CK("x"));
      g_py = (int)GlobalVariableGet(CK("y"));
     }
   else if(GlobalVariableCheck("FAR_last_x"))
     {
      g_px = (int)GlobalVariableGet("FAR_last_x");
      g_py = (int)GlobalVariableGet("FAR_last_y");
     }
   if(GlobalVariableCheck(CK("sca")))
      g_scaleAdj = (int)GlobalVariableGet(CK("sca"));
   else if(GlobalVariableCheck("FAR_sca_last"))
      g_scaleAdj = (int)GlobalVariableGet("FAR_sca_last");
   g_horiz = GlobalVariableCheck(CK("hz")) ? (GlobalVariableGet(CK("hz")) > 0.5) : InpHoriz;
   g_collapsed = GlobalVariableCheck(CK("col")) && (GlobalVariableGet(CK("col")) > 0.5);
   if(GlobalVariableCheck(CK("hKey")))
     {
      g_hKey = (long)GlobalVariableGet(CK("hKey"));
      g_hS = (int)GlobalVariableGet(CK("hS"));
      g_hW = (int)GlobalVariableGet(CK("hW"));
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
   EventSetTimer(2);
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
      if(down && !g_drag && !TrDocked())   // v1.08 : dans le Trader, c'est le Trader qui se déplace
        {
         if(mx >= g_px && mx <= g_px + S(g_W - 124) && my >= g_py && my <= g_py + S(26))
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
         if(g_horiz)
            DrawHorizontal();
         else
            DrawVertical();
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
         GlobalVariableSet("FAR_last_x", g_px);
         GlobalVariableSet("FAR_last_y", g_py);
        }
      return;
     }
   if(id == CHARTEVENT_CUSTOM + 7703)          // v1.08 : le Trader change d'onglet ou bouge
     {
      Redraw();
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
   else if(o == "bh")
     {
      g_horiz = !g_horiz;
      GlobalVariableSet(CK("hz"), g_horiz ? 1 : 0);
      ForgetAll();
     }
   else if(o == "am" || o == "ap")
     {
      g_scaleAdj = (int)MathMax(-50, MathMin(100, g_scaleAdj + (o == "ap" ? 10 : -10)));
      GlobalVariableSet(CK("sca"), g_scaleAdj);
      GlobalVariableSet("FAR_sca_last", g_scaleAdj);
      SetScale();
      ForgetAll();
     }
   else
      return;
   Redraw();
  }
//+------------------------------------------------------------------+
