#include "PageAccessibility.h"

#import <Foundation/Foundation.h>

#include <algorithm>

#include "Messages.h"
#include "include/cef_parser.h"

namespace plume {

namespace {

using Dictionary = CefRefPtr<CefDictionaryValue>;
using List = CefRefPtr<CefListValue>;

constexpr size_t kPartsPerMessage = 400;
/// Longer text is cut for assistive apps only. The page itself is unaffected.
constexpr size_t kMaxCharacters = 8192;
/// Plume keeps no more parts of one page than this, so a longer list of children says nothing more.
constexpr size_t kMaxChildren = 60000;
/// Room for a message's own fields, beside its parts.
constexpr size_t kMessageOverhead = 4096;

int Number(CefRefPtr<CefValue> value) {
  if (!value) return 0;
  if (value->GetType() == VTYPE_STRING) return atoi(value->GetString().ToString().c_str());
  return value->GetType() == VTYPE_DOUBLE ? static_cast<int>(value->GetDouble()) : value->GetInt();
}

/// Copies a text and adds the most bytes it can take in JSON to `size`.
void Copy(Dictionary from, const char* key, Dictionary to, const char* name, size_t& size) {
  if (!from || from->GetType(key) != VTYPE_STRING) return;
  std::u16string text = from->GetString(key).ToString16();
  if (text.empty()) return;
  if (text.size() > kMaxCharacters) {
    text.resize(kMaxCharacters);
    // Never end on half a character.
    if ((text.back() & 0xFC00) == 0xD800) text.pop_back();
  }
  to->SetString(name, text);
  // An escaped character, such as \u003C, is the longest form of one unit.
  size += text.size() * 6;
}

double Fraction(Dictionary from, const char* key) {
  if (!from) return 0;
  return from->GetType(key) == VTYPE_INT ? from->GetInt(key) : from->GetDouble(key);
}

/// Left, top, width and height.
List Place(Dictionary bounds) {
  List place = CefListValue::Create();
  size_t index = 0;
  for (const char* key : {"x", "y", "width", "height"}) place->SetDouble(index++, Fraction(bounds, key));
  return place;
}

/// One part of the page, with the most bytes it can take in JSON.
Dictionary Part(Dictionary node, size_t& size) {
  // Numbers, places, states and names of fields.
  size = 1024;
  Dictionary part = CefDictionaryValue::Create();
  part->SetInt("i", Number(node->GetValue("id")));
  part->SetString("r", node->GetString("role"));
  part->SetList("b", Place(node->GetDictionary("location")));
  if (node->HasKey("offset_container_id")) part->SetInt("o", Number(node->GetValue("offset_container_id")));
  if (node->GetType("child_ids") == VTYPE_LIST) {
    List children = node->GetList("child_ids");
    List ids = CefListValue::Create();
    const size_t count = std::min(children->GetSize(), kMaxChildren);
    for (size_t index = 0; index < count; index++) ids->SetInt(index, Number(children->GetValue(index)));
    size += count * 12;
    part->SetList("c", ids);
  }

  List states = CefListValue::Create();
  size_t count = 0;
  if (node->GetType("state") == VTYPE_LIST) {
    List all = node->GetList("state");
    for (const char* name : {"collapsed", "expanded", "focusable", "ignored", "invisible", "multiline", "protected",
                             "required", "visited"}) {
      for (size_t index = 0; index < all->GetSize(); index++) {
        if (all->GetString(index) == name) {
          states->SetString(count++, name);
          break;
        }
      }
    }
  }
  if (node->GetType("attributes") == VTYPE_DICTIONARY) {
    Dictionary attributes = node->GetDictionary("attributes");
    Copy(attributes, "name", part, "n", size);
    Copy(attributes, "value", part, "v", size);
    Copy(attributes, "description", part, "d", size);
    if (!part->HasKey("d")) Copy(attributes, "placeholder", part, "d", size);
    Copy(attributes, "childTreeId", part, "f", size);
    if (attributes->HasKey("scrollX") || attributes->HasKey("scrollY")) {
      List scroll = CefListValue::Create();
      scroll->SetDouble(0, Number(attributes->GetValue("scrollX")));
      scroll->SetDouble(1, Number(attributes->GetValue("scrollY")));
      part->SetList("p", scroll);
    }
    if (attributes->HasKey("hierarchicalLevel")) part->SetInt("l", Number(attributes->GetValue("hierarchicalLevel")));
    if (attributes->HasKey("textSelStart") && attributes->HasKey("textSelEnd")) {
      List ends = CefListValue::Create();
      ends->SetInt(0, Number(attributes->GetValue("textSelStart")));
      ends->SetInt(1, Number(attributes->GetValue("textSelEnd")));
      part->SetList("t", ends);
    }
    const std::string checked = attributes->GetString("checkedState");
    if (checked == "true") states->SetString(count++, "checked");
    if (checked == "mixed") states->SetString(count++, "mixed");
    if (attributes->GetString("restriction") == "disabled") states->SetString(count++, "disabled");
    if (attributes->GetBool("selected")) states->SetString(count++, "selected");
    if (!part->HasKey("v") && attributes->HasKey("valueForRange")) {
      part->SetString("v", [NSString stringWithFormat:@"%g", attributes->GetDouble("valueForRange")].UTF8String);
    }
  }
  if (count) part->SetList("s", states);
  return part;
}

void Send(Dictionary message, const OutlineSink& sink) {
  CefRefPtr<CefValue> value = CefValue::Create();
  value->SetDictionary(message);
  const std::string text = CefWriteJSON(value, JSON_WRITER_DEFAULT).ToString();
  if (!text.empty() && text.size() <= message::kMaxOutlineBytes) sink(text);
}

Dictionary Begin(const CefString& tree) {
  Dictionary message = CefDictionaryValue::Create();
  message->SetString("tree", tree);
  message->SetBool("end", false);
  return message;
}

}  // namespace

void SendOutline(CefRefPtr<CefValue> value, const OutlineSink& sink) {
  if (!value || value->GetType() != VTYPE_DICTIONARY) return;
  Dictionary all = value->GetDictionary();
  const CefString tree = all->GetString("ax_tree_id");
  if (tree.empty()) return;
  if (all->GetType("updates") == VTYPE_LIST) {
    List updates = all->GetList("updates");
    for (size_t number = 0; number < updates->GetSize(); number++) {
      Dictionary update = updates->GetDictionary(number);
      if (!update) continue;
      List nodes = update->GetType("nodes") == VTYPE_LIST ? update->GetList("nodes") : CefListValue::Create();
      const size_t count = nodes->GetSize();
      size_t next = 0;
      bool first = true;
      // A part that no longer fits opens the next message.
      Dictionary waiting;
      size_t waiting_size = 0;
      do {
        Dictionary message = Begin(tree);
        if (first && update->HasKey("node_id_to_clear")) {
          message->SetInt("clear", Number(update->GetValue("node_id_to_clear")));
        }
        // Only the main document has no document around it.
        if (first && update->GetType("tree_data") == VTYPE_DICTIONARY) {
          message->SetBool("top", !update->GetDictionary("tree_data")->HasKey("parent_tree_id"));
        }
        first = false;
        List parts = CefListValue::Create();
        size_t used = kMessageOverhead;
        size_t index = 0;
        if (waiting) {
          parts->SetDictionary(index++, waiting);
          used += waiting_size;
          waiting = nullptr;
        }
        for (; index < kPartsPerMessage && next < count; next++) {
          Dictionary node = nodes->GetDictionary(next);
          // Single lines of text repeat what the text around them says.
          if (!node || node->GetString("role") == "inlineTextBox") continue;
          size_t size = 0;
          Dictionary part = Part(node, size);
          if (index > 0 && used + size > message::kMaxOutlineBytes) {
            waiting = part;
            waiting_size = size;
            next++;
            break;
          }
          used += size;
          parts->SetDictionary(index++, part);
        }
        message->SetList("nodes", parts);
        if (next >= count && !waiting) {
          message->SetBool("end", true);
          if (update->HasKey("root_id")) message->SetInt("root", Number(update->GetValue("root_id")));
          if (update->GetType("tree_data") == VTYPE_DICTIONARY) {
            Dictionary data = update->GetDictionary("tree_data");
            if (data->HasKey("focus_id")) message->SetInt("focus", Number(data->GetValue("focus_id")));
            if (data->HasKey("focused_tree_id")) message->SetString("focusTree", data->GetString("focused_tree_id"));
          }
        }
        Send(message, sink);
      } while (next < count || waiting);
    }
  }
  if (all->GetType("events") != VTYPE_LIST) return;
  List events = all->GetList("events");
  List kept = CefListValue::Create();
  size_t count = 0;
  for (size_t index = 0; index < events->GetSize() && count < 16; index++) {
    Dictionary event = events->GetDictionary(index);
    const std::string kind = event ? event->GetString("event_type").ToString() : "";
    if (kind != "alert" && kind != "liveRegionChanged") continue;
    Dictionary entry = CefDictionaryValue::Create();
    entry->SetString("e", kind);
    entry->SetInt("i", Number(event->GetValue("id")));
    kept->SetDictionary(count++, entry);
  }
  if (!count) return;
  Dictionary message = Begin(tree);
  message->SetList("events", kept);
  message->SetBool("end", true);
  Send(message, sink);
}

void SendOutlineMoves(CefRefPtr<CefValue> value, const OutlineSink& sink) {
  if (!value || value->GetType() != VTYPE_LIST) return;
  List changes = value->GetList();
  size_t next = 0;
  while (next < changes->GetSize()) {
    CefString tree;
    List moves = CefListValue::Create();
    for (size_t index = 0; index < kPartsPerMessage && next < changes->GetSize(); next++) {
      Dictionary change = changes->GetDictionary(next);
      Dictionary place = change ? change->GetDictionary("new_location") : nullptr;
      if (!place) continue;
      // One report covers one document, so the first name holds for all.
      if (tree.empty()) tree = change->GetString("ax_tree_id");
      Dictionary move = CefDictionaryValue::Create();
      move->SetInt("i", Number(change->GetValue("id")));
      move->SetList("b", Place(place->GetDictionary("bounds")));
      if (place->HasKey("offset_container_id")) move->SetInt("o", Number(place->GetValue("offset_container_id")));
      moves->SetDictionary(index++, move);
    }
    if (tree.empty()) return;
    Dictionary message = Begin(tree);
    message->SetList("moves", moves);
    message->SetBool("end", true);
    Send(message, sink);
  }
}

}  // namespace plume
