// Safari runs this in the page that is shared, and gives what it finds to ShareController.
var ExtensionPreprocessingJS = {
  run: function (page) {
    page.completionFunction({ url: document.URL, html: "<!DOCTYPE html>" + document.documentElement.outerHTML });
  },
};
