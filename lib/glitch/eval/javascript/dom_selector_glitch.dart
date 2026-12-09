const domSelectorJsGlitch = '''
Element.prototype.hasAttr = function (attr) {
    return sendMessage("ele_has_attr", JSON.stringify([attr, this.key]));
};
Element.prototype.xpath = function (xpath) {
    return JSON.parse(
        sendMessage("ele_xpath", JSON.stringify([xpath, this.key]))
    ) || [];
};
Element.prototype.xpathFirst = function (xpath) {
    return sendMessage("ele_xpathFirst", JSON.stringify([xpath, this.key]));
};
void 0;
''';
